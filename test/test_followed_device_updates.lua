-- The drivers that follow another device's variable listen to it again once that device's driver updates.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_followed_device_updates.lua

require("c4_shim")
local T = require("testlib")
local H = require("license_harness")

local ROOM, LIGHT, TIMER = 19, 400, 809
ShimSetDevices({
  [ROOM] = { deviceName = "Office", driverFileName = "roomdevice.c4i" },
  [LIGHT] = { deviceName = "Desk Lamp", driverFileName = "light_v2.c4i", roomId = ROOM, roomName = "Office" },
  [TIMER] = { deviceName = "Fan Timer", driverFileName = "timer_extractfan.c4z", roomId = ROOM, roomName = "Office" },
})
H.rooms = { [ROOM] = "Office" }
H.deviceVars = {
  [ROOM] = { [1000] = "0", [1010] = "0", [1011] = "30", [1015] = "100", [1016] = "1", [1020] = "0" },
  [LIGHT] = { [1000] = "0" },
  [TIMER] = { [1001] = "0", [1002] = "0", [1003] = "0" },
}
function C4:RoomGetId()
  return ROOM
end

local listens = {}
function C4:RegisterVariableListener(deviceId, variableId)
  local key = deviceId .. ":" .. variableId
  listens[key] = (listens[key] or 0) + 1
  return true
end

local CASES = {
  { "light_relay", "a light", { ["Convert Lights To Relays"] = tostring(LIGHT) }, LIGHT, { 1000 } },
  {
    "humidity_alert",
    "a light switch",
    { ["Control Method"] = "Light Switch", ["Light Switches"] = tostring(LIGHT) },
    LIGHT,
    { 1000 },
  },
  {
    "humidity_alert",
    "a timer",
    { ["Control Method"] = "Timer", ["Timers"] = tostring(TIMER) },
    TIMER,
    { 1001, 1002, 1003 },
  },
  { "source_volume", "its room", {}, ROOM, { 1000 } },
}

for _, case in ipairs(CASES) do
  local driver, what, properties, device, variables = unpack(case)
  T.section(driver .. ": " .. what)
  listens = {}
  H.load(driver, H.LICENSED, properties)
  for _, variable in ipairs(variables) do
    local key = device .. ":" .. variable
    local before = listens[key]
    T.truthy(key .. " is followed", before)
    OnSystemEvent(
      string.format(
        '<c4soap async="1" name="OnVariableAdded" result="0"><param name="iddevice" type="ulong">%d</param>'
          .. '<param name="idvariable" type="ulong">%d</param></c4soap>',
        device,
        variable
      )
    )
    T.eq("and again once it is added back", listens[key], (before or 0) + 1)
  end
end

T.section("light_relay: a light that comes back as it was")
do
  H.load("light_relay", H.LICENSED, { ["Convert Lights To Relays"] = tostring(LIGHT) })
  OnWatchedVariableChanged(LIGHT, 1000, "1")
  local told = {}
  function SendToProxy(_, command)
    told[#told + 1] = command
  end
  OnWatchedVariableChanged(LIGHT, 1000, "1")
  T.eq("sends no relay event", told, {})
  OnWatchedVariableChanged(LIGHT, 1000, "0")
  T.eq("and its next change does", told, { "OPENED" })
end

if H.gate and H.gate._timer then
  H.gate._timer:Cancel()
end

T.finish()
