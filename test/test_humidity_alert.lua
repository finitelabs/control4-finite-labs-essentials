-- The Humidity Alert driver: its DriverCentral license gate, its contact, events and variables, and its reference
-- sensor. The switched devices it runs are in test_humidity_alert_devices.lua.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_humidity_alert.lua

local T = require("testlib")

require("c4_shim")

-- The Humidity Alert's DriverCentral license gate, with the real cloud client (license_harness.lua).
do
  local H = require("license_harness")

  H.standardChecks(
    "humidity_alert",
    nil,
    {
      {
        "a Start Alert command",
        function()
          ExecuteCommand("Start Alert", { Minutes = "5" })
        end,
      },
      {
        "a Clear Alert command",
        function()
          ExecuteCommand("Clear Alert", {})
        end,
      },
    },
    "Ready",
    function(sent)
      T.check("the inputs are asked for their readings again", sent:find("GET_VALUE", 1, true) ~= nil, sent)
    end
  )
end

-- The Humidity Alert's contact, events and variables: a start fires Closed and an end fires Opened exactly once,
-- whatever ends the alert, and a start of the driver or a bind tells the state silently.
do
  local H = require("license_harness")
  local bindings = require("lib.bindings")

  -- The driver reads the time from os.time; the test moves it.
  local clock = 1800000000
  local realTime = os.time
  os.time = function()
    return clock
  end

  --- The driver's variables as "name=id", in id order: Control4 programming binds to the id.
  local function variableIds()
    local out = {}
    for name, value in pairs(require("lib.values"):getValues()) do
      out[#out + 1] = { name = name, id = value.id }
    end
    table.sort(out, function(a, b)
      return a.id < b.id
    end)
    for i, entry in ipairs(out) do
      out[i] = entry.name .. "=" .. tostring(entry.id)
    end
    return table.concat(out, ", ")
  end

  local attribs = {}
  function C4:SetPropertyAttribs(name, value)
    attribs[name] = value
  end

  local function humidityInput()
    return bindings:getDynamicBinding("Input", "humidity").bindingId
  end

  local function temperatureInput()
    return bindings:getDynamicBinding("Input", "temperature").bindingId
  end

  local function output()
    return bindings:getDynamicBinding("Output", "contact").bindingId
  end

  --- What `fn` tells the contact output and which events it fires, joined by "; " ("" for nothing).
  local function told(fn)
    local effects = H.run(fn)
    local prefix = "proxy " .. output() .. " "
    local out = {}
    for line in (effects .. "; "):gmatch("(.-); ") do
      if line:sub(1, #prefix) == prefix then
        out[#out + 1] = line:sub(#prefix + 1)
      elseif line:sub(1, 6) == "event " then
        out[#out + 1] = line
      end
    end
    return table.concat(out, "; ")
  end

  --- Let `n` minutes pass, with the driver's timers firing each minute.
  local function minutes(n)
    for _ = 1, n do
      clock = clock + 60
      ShimFireTimers()
    end
  end

  --- A humidity report, with a temperature report just before it when one is given, then a minute.
  local function report(rh, celsius)
    return told(function()
      if celsius then
        ReceivedFromProxy(temperatureInput(), "VALUE_CHANGED", { CELSIUS = tostring(celsius) })
      end
      ReceivedFromProxy(humidityInput(), "VALUE_CHANGED", { VALUE = tostring(rh) })
      minutes(1)
    end)
  end

  local function command(name, params)
    return told(function()
      ExecuteCommand(name, params or {})
    end)
  end

  local function setProperty(name, value)
    return told(function()
      UpdateProperty(name, value, true)
    end)
  end

  local function start(overrides, answer)
    return told(function()
      ShimPersistLand()
      H.load("humidity_alert", answer or H.LICENSED, overrides)
      H.reads(1)
    end)
  end

  --- A resting room, so the next jump is measured from 45 percent.
  local function rest()
    for _ = 1, 4 do
      report(45, 22)
    end
  end

  T.section("humidity_alert: a start tells the contact its state silently and creates the variables in order")
  T.eq("the first load", start(), "STATE_OPENED")
  T.eq("the variables", variableIds(), "Alert Active=1001, Alert Reason=1002, Humidity Rise=1003")
  T.eq("Alert", Properties["Alert"], "Clear")

  T.section("humidity_alert: the first reading only sets the baseline")
  setProperty("Detection Mode", "Rise or Threshold")
  T.eq("a first reading above the threshold", report(90, 22), "")
  setProperty("Detection Mode", "Rise")
  start()

  T.section("humidity_alert: a shower fires Closed once, and its recovery fires Opened once")
  rest()
  T.eq("a jump", report(75, 23), "CLOSED; event Alert Started")
  T.eq("Alert", Properties["Alert"], "Active (Rise)")
  T.eq("Alert Active", Variables["Alert Active"], "1")
  T.eq("Alert Reason", Variables["Alert Reason"], "Rise")
  T.eq("Humidity Rise", tonumber(Variables["Humidity Rise"]), 30)
  T.eq("Start Humidity", Properties["Start Humidity"], "45 %")
  T.eq("still rising", report(95, 25), "")
  T.eq("Peak Humidity", Properties["Peak Humidity"], "95 %")
  T.eq("the room recovers, and the run-on starts", report(50, 22), "")
  local cleared = told(function()
    minutes(11)
  end)
  T.eq("the run-on ends", cleared, "OPENED; event Alert Cleared")
  T.eq("Alert Active", Variables["Alert Active"], "0")
  T.eq("Alert Reason", Variables["Alert Reason"], "")
  T.eq("Humidity Rise", tonumber(Variables["Humidity Rise"]), 0)
  T.eq("Peak Humidity", Properties["Peak Humidity"], "")

  T.section("humidity_alert: an alert that reaches its maximum says so")
  start({ ["Maximum Alert Time"] = "5" })
  rest()
  T.eq("a jump", report(90, 24), "CLOSED; event Alert Started")
  local timedOut = told(function()
    for _ = 1, 6 do
      report(90, 24)
    end
  end)
  T.eq("the maximum", timedOut, "OPENED; event Alert Cleared; event Alert Timed Out")

  T.section("humidity_alert: commands")
  start()
  T.eq("Start Alert", command("Start Alert", { Minutes = "5" }), "CLOSED; event Alert Started")
  T.eq("Alert", Properties["Alert"], "Active (Manual)")
  T.eq("Start Alert again", command("Start Alert", { Minutes = "5" }), "")
  T.eq("Clear Alert", command("Clear Alert"), "OPENED; event Alert Cleared")
  T.eq("Clear Alert again", command("Clear Alert"), "")
  command("Start Alert", { Minutes = "5" })
  local expired = told(function()
    minutes(6)
  end)
  T.eq("a manual alert ends at its time, and is not a time-out", expired, "OPENED; event Alert Cleared")

  T.section("humidity_alert: Detection disabled ends an alert and starts none")
  command("Start Alert", { Minutes = "30" })
  T.eq("Disable Detection", command("Disable Detection"), "OPENED; event Alert Cleared")
  T.eq("Detection", Properties["Detection"], "Disabled")
  T.eq("Alert", Properties["Alert"], "Clear (detection disabled)")
  rest()
  T.eq("a jump while disabled", report(80, 23), "")
  T.eq("Enable Detection", command("Enable Detection"), "")
  T.eq("Detection", Properties["Detection"], "Enabled")

  T.section("humidity_alert: the humidity input unbound ends an alert with its programming")
  start()
  command("Start Alert", { Minutes = "30" })
  local unbound = told(function()
    OnBindingChanged(humidityInput(), "HUMIDITY_VALUE", false, 500, 1)
  end)
  T.eq("unbound", unbound, "OPENED; event Alert Cleared")

  T.section("humidity_alert: a bind of a sensor asks it for its value at once")
  for _, input in ipairs({ { humidityInput(), "HUMIDITY_VALUE" }, { temperatureInput(), "TEMPERATURE_VALUE" } }) do
    local asked = H.run(function()
      OnBindingChanged(input[1], input[2], true, 502, 1)
    end)
    T.eq(input[2] .. " bound", asked:find("proxy " .. input[1] .. " GET_VALUE", 1, true) ~= nil, true)
    local unasked = H.run(function()
      OnBindingChanged(input[1], input[2], false, 502, 1)
    end)
    T.eq(input[2] .. " unbound asks nothing", unasked:find("GET_VALUE", 1, true), nil)
  end

  T.section("humidity_alert: a bind of the contact tells the state silently")
  command("Start Alert", { Minutes = "30" })
  local bound = told(function()
    OnBindingChanged(output(), "CONTACT_SENSOR", true, 501, 1)
  end)
  T.eq("bound during an alert", bound, "STATE_CLOSED")
  local unboundOutput = told(function()
    OnBindingChanged(output(), "CONTACT_SENSOR", false, 501, 1)
  end)
  T.eq("unbound", unboundOutput, "")

  T.section("humidity_alert: a restart during an alert tells it silently, and its end still fires")
  T.eq("a restart", start(), "STATE_CLOSED")
  T.eq("Alert Active", Variables["Alert Active"], "1")
  T.eq("Clear Alert", command("Clear Alert"), "OPENED; event Alert Cleared")

  T.section("humidity_alert: an alert that ended while the controller was down is ended at the first tick")
  command("Start Alert", { Minutes = "5" })
  ShimPersistLand()
  clock = clock + 2 * 60 * 60
  T.eq("a restart two hours later", start(), "STATE_CLOSED")
  local firstTick = told(function()
    minutes(1)
  end)
  T.eq("the first tick", firstTick, "OPENED; event Alert Cleared")

  T.section("humidity_alert: the property replay at a start decides nothing")
  command("Start Alert", { Minutes = "30" })
  T.eq("a restart with Detection disabled", start({ ["Detection"] = "Disabled" }), "STATE_CLOSED")
  local afterReplay = told(function()
    minutes(1)
  end)
  T.eq("the first tick ends it with its programming", afterReplay, "OPENED; event Alert Cleared")

  T.section("humidity_alert: a license lapse ends an alert with Opened and no events")
  start(nil, H.INVALID)
  T.eq(
    "Start Alert while the gate still runs",
    command("Start Alert", { Minutes = "60" }),
    "CLOSED; event Alert Started"
  )
  local lapsed = told(function()
    H.reads(30)
  end)
  T.eq("the gate stops the driver", lapsed, "OPENED")
  T.eq("Driver Status", Properties["Driver Status"], "No active license")

  T.section("humidity_alert: Reset Driver ends an alert first and creates the variables again in order")
  start()
  command("Start Alert", { Minutes = "30" })
  local reset = told(function()
    ExecuteCommand("Reset_Driver", { ["Are You Sure?"] = "Yes" })
  end)
  T.eq("reset", reset, "OPENED; event Alert Cleared; STATE_OPENED")
  T.eq("the variables", variableIds(), "Alert Active=1001, Alert Reason=1002, Humidity Rise=1003")
  T.eq("Alert", Properties["Alert"], "Clear")

  T.section("humidity_alert: a mode hides the settings it does not use")
  start()
  setProperty("Detection Mode", "Threshold")
  T.eq("Rise Amount", attribs["Rise Amount"], 1)
  T.eq("Recovery", attribs["Recovery"], 1)
  T.eq("Alert Above", attribs["Alert Above"], 0)
  setProperty("Detection Mode", "Rise")
  T.eq("Rise Amount", attribs["Rise Amount"], 0)
  T.eq("Clear Below", attribs["Clear Below"], 1)
  T.eq("a hidden setting keeps its value", Properties["Clear Below"], "70")

  T.section("humidity_alert: a sample is a humidity report with the newest temperature")
  start()
  report(45, 22)
  told(function()
    ReceivedFromProxy(temperatureInput(), "VALUE_CHANGED", { CELSIUS = "30" })
    minutes(1)
  end)
  T.eq("a temperature report alone makes no sample", Properties["Temperature"], "22 °C / 71.6 °F")
  told(function()
    ReceivedFromProxy(humidityInput(), "VALUE_CHANGED", { VALUE = "46" })
    ReceivedFromProxy(temperatureInput(), "VALUE_CHANGED", { CELSIUS = "23" })
    minutes(1)
  end)
  T.eq("a temperature just after its humidity joins it", Properties["Temperature"], "23 °C / 73.4 °F")
  T.eq("Humidity", Properties["Humidity"], "46 %")
  T.contains("Dew Point", Properties["Dew Point"], "°C / ")

  T.section("humidity_alert: a sensor that never pauses still makes samples")
  start()
  report(45, 22)
  local setTimer = SetTimer
  local armed = 0
  function SetTimer(name, ...)
    if name == "PairSample" then
      armed = armed + 1
    end
    return setTimer(name, ...)
  end
  for i = 1, 40 do
    ReceivedFromProxy(humidityInput(), "VALUE_CHANGED", { VALUE = tostring(45 + i / 10) })
  end
  T.eq("40 reports in a row arm the pairing wait once, so it runs out", armed, 1)
  minutes(1)
  T.eq("and the newest of them is the sample", Properties["Humidity"], "49 %")
  SetTimer = setTimer

  T.section("humidity_alert: a silent sensor fires its event once, and the conditionals follow")
  start({ ["Sensor Timeout"] = "1" })
  report(45, 22)
  local silent = told(function()
    minutes(70)
  end)
  T.eq("an hour of silence", silent, "event Humidity Sensor Stale")
  T.truthy("stale is", TestCondition("HUMIDITY_SENSOR_STALE", { VALUE = "Stale", LOGIC = "EQUAL" }))
  T.falsy("stale is not", TestCondition("HUMIDITY_SENSOR_STALE", { VALUE = "Stale", LOGIC = "NOT_EQUAL" }))
  T.eq("Alert", Properties["Alert"], "Clear (humidity sensor stale)")
  report(45, 22)
  T.falsy("a report restores it", TestCondition("HUMIDITY_SENSOR_STALE", { VALUE = "Stale", LOGIC = "EQUAL" }))
  T.falsy("no alert", TestCondition("ALERT_ACTIVE", { VALUE = "Active", LOGIC = "EQUAL" }))
  command("Start Alert", { Minutes = "5" })
  T.truthy("an alert", TestCondition("ALERT_ACTIVE", { VALUE = "Active", LOGIC = "EQUAL" }))
  T.truthy("not clear", TestCondition("ALERT_ACTIVE", { VALUE = "Clear", LOGIC = "NOT_EQUAL" }))
  command("Clear Alert")

  os.time = realTime
  if H.gate and H.gate._timer then
    H.gate._timer:Cancel()
  end
end

-- The Humidity Alert's reference sensor: two inputs that exist only while Reference Sensor is Enabled, whose readings
-- correct how the room's own are judged and never start or end an alert themselves.
do
  local H = require("license_harness")
  local bindings = require("lib.bindings")

  -- The driver reads the time from os.time; the test moves it.
  local realTime = os.time
  local clock = 1800000000
  os.time = function()
    return clock
  end

  function C4:SetPropertyAttribs(_name, _value) end

  --- An input's connection id, nil while it does not exist.
  local function input(key)
    local binding = bindings:getDynamicBinding("Input", key)
    return binding and binding.bindingId or nil
  end

  local function contact()
    return bindings:getDynamicBinding("Output", "contact").bindingId
  end

  --- The ids of the connections every configuration has.
  local function coreIds()
    return { input("humidity"), input("temperature"), contact() }
  end

  --- What `fn` tells the contact and which events it fires, joined by "; ".
  local function did(fn)
    local effects = H.run(fn)
    local prefix = "proxy " .. contact() .. " "
    local out = {}
    for line in (effects .. "; "):gmatch("(.-); ") do
      if line:sub(1, #prefix) == prefix then
        out[#out + 1] = line:sub(#prefix + 1)
      elseif line:sub(1, 6) == "event " then
        out[#out + 1] = line
      end
    end
    return table.concat(out, "; ")
  end

  --- Let `n` minutes pass, with the driver's timers firing each minute.
  local function minutes(n)
    for _ = 1, n do
      clock = clock + 60
      ShimFireTimers()
    end
  end

  --- A room humidity report, then a minute.
  local function report(rh)
    return did(function()
      ReceivedFromProxy(input("humidity"), "VALUE_CHANGED", { VALUE = tostring(rh) })
      minutes(1)
    end)
  end

  --- A reference humidity report, with its temperature just before it when one is given, then a minute.
  local function reference(rh, celsius)
    return did(function()
      if celsius then
        ReceivedFromProxy(input("reference_temperature"), "VALUE_CHANGED", { CELSIUS = tostring(celsius) })
      end
      ReceivedFromProxy(input("reference_humidity"), "VALUE_CHANGED", { VALUE = tostring(rh) })
      minutes(1)
    end)
  end

  local function setProperty(name, value)
    return did(function()
      UpdateProperty(name, value, true)
    end)
  end

  local function start(overrides)
    return H.run(function()
      ShimPersistLand()
      H.load("humidity_alert", H.LICENSED, overrides)
      H.reads(1)
    end)
  end

  --- A fresh driver in a resting room at 45 percent.
  local function fresh(overrides)
    start()
    ExecuteCommand("Reset_Driver", { ["Are You Sure?"] = "Yes" })
    local effects = start(overrides)
    for _ = 1, 4 do
      report(45)
    end
    return effects
  end

  local ENABLED = { ["Reference Sensor"] = "Enabled" }

  T.section("humidity_alert reference: the inputs exist only while Reference Sensor is Enabled")
  fresh()
  local core = coreIds()
  T.eq("Disabled has no reference inputs", { input("reference_humidity"), input("reference_temperature") }, {})
  T.eq("and says so", Properties["Reference"], "Not used")
  setProperty("Reference Sensor", "Enabled")
  T.eq(
    "Enabled makes both",
    { input("reference_humidity") ~= nil, input("reference_temperature") ~= nil },
    { true, true }
  )
  T.eq("the other connections keep their ids", coreIds(), core)
  T.eq("nothing heard yet", Properties["Reference"], "Waiting for a reading")
  setProperty("Reference Sensor", "Disabled")
  T.eq("Disabled removes both", { input("reference_humidity"), input("reference_temperature") }, {})
  T.eq("the other connections keep their ids", coreIds(), core)
  setProperty("Control Method", "Relay")
  setProperty("Reference Sensor", "Enabled")
  T.eq("beside a relay, the other connections keep their ids", coreIds(), core)
  setProperty("Control Method", "None")
  T.eq("and the reference inputs outlive the relay", input("reference_humidity") ~= nil, true)

  T.section("humidity_alert reference: a bind of a reference input asks the sensor for its value at once")
  fresh(ENABLED)
  for _, key in ipairs({ "reference_humidity", "reference_temperature" }) do
    local id = input(key)
    local asked = H.run(function()
      OnBindingChanged(id, "", true, 503, 1)
    end)
    T.eq(key .. " bound", asked:find("proxy " .. id .. " GET_VALUE", 1, true) ~= nil, true)
    local unasked = H.run(function()
      OnBindingChanged(id, "", false, 503, 1)
    end)
    T.eq(key .. " unbound asks nothing", unasked:find("GET_VALUE", 1, true), nil)
  end

  T.section("humidity_alert reference: its reports correct the room's and start nothing")
  fresh(ENABLED)
  T.eq("a reference report", reference(47, 21), "")
  T.eq("is in use", Properties["Reference"], "In use: 47 %")
  T.eq("and is no reading of the room", Properties["Humidity"], "45 %")
  T.eq("a reference jump starts nothing", reference(80, 21), "")
  reference(47, 21)
  did(function()
    ReceivedFromProxy(input("reference_temperature"), "VALUE_CHANGED", { CELSIUS = "30" })
    minutes(1)
  end)
  T.eq("a reference temperature alone makes no sample", Properties["Reference"], "In use: 47 %")

  local setTimer = SetTimer
  local armed = 0
  function SetTimer(name, ...)
    if name == "PairReference" then
      armed = armed + 1
    end
    return setTimer(name, ...)
  end
  for i = 1, 40 do
    ReceivedFromProxy(input("reference_humidity"), "VALUE_CHANGED", { VALUE = tostring(47 + i / 10) })
  end
  T.eq("40 reports in a row arm the pairing wait once", armed, 1)
  minutes(1)
  T.eq("and the newest of them is in use", Properties["Reference"], "In use: 51 %")
  SetTimer = setTimer

  T.section("humidity_alert reference: a rise the house shares is not the room's")
  fresh(ENABLED)
  reference(47)
  reference(55)
  T.eq("the room up 8 with the house up 8", report(53), "")
  did(function()
    OnBindingChanged(input("reference_humidity"), "HUMIDITY_VALUE", false, 700, 1)
  end)
  T.eq("an unbound reference is forgotten", Properties["Reference"], "Waiting for a reading")
  T.eq("and the same rise then starts an alert", report(61), "CLOSED; event Alert Started")
  ExecuteCommand("Clear_Alert", {})

  fresh(ENABLED)
  reference(47)
  T.eq("a shower with the house steady starts at once", report(70), "CLOSED; event Alert Started")
  ExecuteCommand("Clear_Alert", {})

  T.section("humidity_alert reference: a fixed level needs the room wetter than the house")
  fresh({ ["Reference Sensor"] = "Enabled", ["Detection Mode"] = "Threshold" })
  reference(80)
  T.eq("above the level with the house as humid", report(85), "")
  reference(60)
  T.eq("above the level with the house drier", report(85), "CLOSED; event Alert Started")
  ExecuteCommand("Clear_Alert", {})

  T.section("humidity_alert reference: a silent reference is not used")
  fresh({ ["Reference Sensor"] = "Enabled", ["Sensor Timeout"] = "1" })
  reference(47)
  for _ = 1, 70 do
    report(45)
  end
  T.eq("after the Sensor Timeout", Properties["Reference"], "Silent, not in use")
  reference(48)
  T.eq("until it reports again", Properties["Reference"], "In use: 48 %")

  T.section("humidity_alert reference: starts and resets")
  fresh(ENABLED)
  reference(47)
  local effects = start(ENABLED)
  T.eq("after a restart it waits to hear the reference again", Properties["Reference"], "Waiting for a reading")
  T.contains("and asks for its humidity", effects, "proxy " .. input("reference_humidity") .. " GET_VALUE")
  T.contains("and its temperature", effects, "proxy " .. input("reference_temperature") .. " GET_VALUE")
  ExecuteCommand("Reset_Driver", { ["Are You Sure?"] = "Yes" })
  T.eq("Reset Driver returns Reference Sensor to Disabled", Properties["Reference Sensor"], "Disabled")
  T.eq("and removes its inputs", { input("reference_humidity"), input("reference_temperature") }, {})
  T.eq("and says so", Properties["Reference"], "Not used")

  os.time = realTime
  if H.gate and H.gate._timer then
    H.gate._timer:Cancel()
  end
end

T.finish()
