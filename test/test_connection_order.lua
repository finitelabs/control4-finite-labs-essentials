-- New connections are made in a fixed order, since Composer lists a driver's connections in the order they were made
-- and keeps it: the Light Relay's relays by light name, and the Sensor Aggregator's temperature block before its
-- humidity block. Each load runs with pairs() walking every table forwards and then backwards, so neither order comes
-- out right by chance.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_connection_order.lua

require("c4_shim")
local T = require("testlib")
local H = require("license_harness")

--- Run `fn` while pairs() walks every table in one fixed order of its keys, ascending or descending.
--- @param descending boolean
--- @param fn fun()
local function ordered(descending, fn)
  local forwards = pairs
  function pairs(t)
    local keys = {}
    for k in forwards(t) do
      keys[#keys + 1] = k
    end
    table.sort(keys, function(a, b)
      local x, y = tostring(a), tostring(b)
      if descending then
        return x > y
      end
      return x < y
    end)
    local i = 0
    return function()
      i = i + 1
      if keys[i] ~= nil then
        return keys[i], t[keys[i]]
      end
    end
  end
  local ok, err = pcall(fn)
  pairs = forwards
  assert(ok, err)
end

--- A fresh item: no connections and nothing saved.
local function fresh()
  ShimResetDynamicBindings()
  local persist = require("lib.persist")
  for _, key in ipairs({ "ConnectionBindings", "ConvertedLights" }) do
    persist:delete(key)
  end
end

--- Every dynamic connection's name, in the order they were made.
--- @return string[]
local function made()
  local ids = {}
  for id in pairs(ShimDynamicBindings()) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  local names = {}
  for _, id in ipairs(ids) do
    names[#names + 1] = ShimDynamicBindings()[id].name
  end
  return names
end

--------------------------------------------------------------------------------
T.section("light_relay: lights picked together get their relays by name")
--------------------------------------------------------------------------------
do
  local ROOM = 1
  ShimSetDevices({
    [ROOM] = { deviceName = "Office", driverFileName = "roomdevice.c4i" },
    [300] = { deviceName = "Alpha Lamp", driverFileName = "light_v2.c4i", roomId = "1", roomName = "Office" },
    [100] = { deviceName = "Zeta Lamp", driverFileName = "light_v2.c4i", roomId = "1", roomName = "Office" },
    [200] = { deviceName = "Mid Lamp", driverFileName = "light_v2.c4i", roomId = "1", roomName = "Office" },
  })
  H.rooms = { [ROOM] = "Office" }
  for _, id in ipairs({ 100, 200, 300 }) do
    H.deviceVars[id] = { [1000] = "0" }
  end
  for _, descending in ipairs({ false, true }) do
    fresh()
    ordered(descending, function()
      H.load("light_relay", H.LICENSED, { ["Convert Lights To Relays"] = "100,200,300" })
    end)
    local names = made()
    local relays = {}
    for _, name in ipairs(names) do
      if name:match("Lamp") then
        relays[#relays + 1] = name
      end
    end
    T.eq(
      "three lights in one pick, pairs " .. (descending and "backwards" or "forwards"),
      table.concat(relays, ", "),
      "Office > Alpha Lamp, Office > Mid Lamp, Office > Zeta Lamp"
    )
  end
end

--------------------------------------------------------------------------------
T.section("sensor_aggregator: a new item makes its temperature block before its humidity block")
--------------------------------------------------------------------------------
do
  for _, descending in ipairs({ false, true }) do
    fresh()
    ordered(descending, function()
      H.load("sensor_aggregator", H.LICENSED, {})
    end)
    T.eq(
      "the default inputs, pairs " .. (descending and "backwards" or "forwards"),
      table.concat(made(), ", "),
      "Aggregated Temperature, Temperature Input 1, Temperature Input 2, "
        .. "Aggregated Humidity, Humidity Input 1, Humidity Input 2"
    )
  end
end

if H.gate and H.gate._timer then
  H.gate._timer:Cancel()
end
T.finish()
