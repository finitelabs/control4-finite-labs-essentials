--- Light Relay Driver
--#ifndef DRIVERCENTRAL
DRIVER_GITHUB_REPO = "finitelabs/control4-finite-labs-essentials"
--#endif
require("lib.utils")
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.lib")
require("drivers-common-public.global.timer")

JSON = require("JSON")

local log = require("lib.logging")
local bindings = require("lib.bindings")
local persist = require("lib.persist")
local constants = require("constants")
local updateSettings = require("lib.update-settings")
local variableListeners = require("lib.variable-listeners")
--#ifdef DRIVERCENTRAL
local drivercentral = require("lib.drivercentral")
local supportCode = require("lib.support-code")
local diagnostics = require("lib.diagnostics")
--#endif
--#ifndef DRIVERCENTRAL
local githubUpdater = require("lib.github-updater")
--#endif

--- Whether the driver may act: a DriverCentral build stops while it has no license, and an OSS build never does.
--- @return boolean
local function licensed()
  local ok = true
  --#ifdef DRIVERCENTRAL
  ok = drivercentral:licensed()
  --#endif
  return ok
end

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------

--- Namespace for relay output bindings
local NS_RELAY = "Convert Lights To Relays"

--- Persist key for converted light device IDs
local PERSIST_CONVERTED_LIGHTS = "ConvertedLights"

--#ifndef DRIVERCENTRAL
--- Get all device IDs for instances of this driver, sorted ascending.
--- @return integer[]
local function getDriverIds()
  local drivers = C4:GetDevicesByC4iName(C4:GetDriverFileName()) or {}
  local ids = {}
  for id, _ in pairs(drivers) do
    table.insert(ids, tointeger(id))
  end
  table.sort(ids)
  return ids
end
--#endif

--------------------------------------------------------------------------------
-- Initialization
--------------------------------------------------------------------------------

function OnDriverInit()
  --#ifdef DRIVERCENTRAL
  drivercentral:startClient()
  --#else
  C4:AllowExecute(true)
  --#endif
  gInitialized = false
  log:setLogName(C4:GetDeviceData(C4:GetDeviceID(), "name"))
  log:setLogLevel(Properties["Log Level"])
  log:setLogMode(Properties["Log Mode"])
  log:trace("OnDriverInit()")

  -- Restore persisted state
  bindings:restoreBindings()
end

function OnDriverLateInit()
  log:trace("OnDriverLateInit()")

  if not CheckMinimumVersion("Driver Status") then
    return
  end

  -- Fire OnPropertyChanged for all properties
  -- The router runs each handler in its own xpcall and reports its error, so the rest still run.
  for p, _ in pairs(Properties) do
    OnPropertyChanged(p)
  end

  --#ifndef DRIVERCENTRAL
  SetTimer("UpdateCheck", 30 * ONE_MINUTE, function()
    -- Recompute leader each cycle in case the previous leader was removed
    local isLeaderInstance = Select(getDriverIds(), 1) == C4:GetDeviceID()
    if isLeaderInstance and toboolean(Properties["Automatic Updates"]) then
      log:info("Checking for driver update (leader instance)")
      UpdateDrivers()
    end
  end, true)
  --#endif

  gInitialized = true
  UpdateProperty("Driver Status", "Ready")

  --#ifdef DRIVERCENTRAL
  drivercentral:startGate(diagnostics:wrap(function(active)
    if not active then
      UpdateProperty("Driver Status", drivercentral.UNLICENSED_STATUS)
      return
    end
    UpdateProperty("Driver Status", "Ready")
    -- Each relay takes its light's state as it is now, with no programming event.
    for lightDeviceId in pairs(ParseDeviceIdPropertyList("Convert Lights To Relays")) do
      local relayBinding = bindings:getDynamicBinding(NS_RELAY, lightDeviceId)
      if relayBinding then
        local on = toboolean(C4:GetDeviceVariable(lightDeviceId, 1000))
        SendToProxy(relayBinding.bindingId, on and "STATE_CLOSED" or "STATE_OPENED", {}, "NOTIFY")
      end
    end
  end, "LicenseGate"))
  --#endif
end

--#ifdef DRIVERCENTRAL
OnDriverLateInit = diagnostics:wrapLateInit(OnDriverLateInit)
--#endif

--------------------------------------------------------------------------------
-- Standard OPC Handlers
--------------------------------------------------------------------------------

function OPC.Driver_Status(propertyValue)
  log:trace("OPC.Driver_Status('%s')", propertyValue)
  if not gInitialized then
    UpdateProperty("Driver Status", "Initializing", false)
    return
  end
end

function OPC.Driver_Version(propertyValue)
  log:trace("OPC.Driver_Version('%s')", propertyValue)
  C4:UpdateProperty("Driver Version", C4:GetDriverConfigInfo("version"))
end

function OPC.Log_Mode(propertyValue)
  log:trace("OPC.Log_Mode('%s')", propertyValue)
  log:setLogMode(propertyValue)
  CancelTimer("LogMode")
  if not log:isEnabled() then
    UpdateProperty("Log Level", "3 - Info", true)
    return
  end
  log:warn("Log mode '%s' will expire in 3 hours", propertyValue)
  SetTimer("LogMode", 3 * ONE_HOUR, function()
    log:warn("Setting log mode to 'Off' (timer expired)")
    UpdateProperty("Log Mode", "Off", true)
  end)
  OnPropertyChanged("Log Level")
end

function OPC.Log_Level(propertyValue)
  log:trace("OPC.Log_Level('%s')", propertyValue)
  log:setLogLevel(propertyValue)
end

function OPC.Automatic_Updates(propertyValue)
  log:trace("OPC.Automatic_Updates('%s')", propertyValue)
  if not gInitialized then
    return
  end
  updateSettings:share("Automatic Updates", propertyValue, { "light_relay.c4z" })
end

--#ifndef DRIVERCENTRAL
function OPC.Update_Channel(propertyValue)
  log:trace("OPC.Update_Channel('%s')", propertyValue)
  if not gInitialized then
    return
  end
  updateSettings:share("Update Channel", propertyValue, { "light_relay.c4z" })
end
--#endif

--- An update setting changed on another item.
function EC.SET_UPDATE_SETTING(params)
  log:trace("EC.SET_UPDATE_SETTING(%s)", params)
  updateSettings:take(params)
end

--#ifdef DRIVERCENTRAL
--- Not logged: the value is the code.
function OPC.Support_Code(propertyValue)
  supportCode:enter(propertyValue)
end

--- Turns Cloud Monitoring on or off.
--- @param propertyValue string
function OPC.Cloud_Monitoring(propertyValue)
  diagnostics:setEnabled(propertyValue == "Enabled")
end

--- Prints a diagnostics report, and sends it while Cloud Monitoring is on.
function EC.DiagnosticsSnapshot()
  diagnostics:dumpSnapshot()
end
--#endif

--------------------------------------------------------------------------------
-- Light Relay Logic
--------------------------------------------------------------------------------

function OPC.Convert_Lights_To_Relays(propertyValue)
  log:trace("OPC.Convert_Lights_To_Relays('%s')", propertyValue)

  -- Get all previously configured light devices
  local previousLights = {}
  for deviceIdStr in string.gmatch(persist:get(PERSIST_CONVERTED_LIGHTS, ""), "(%d+)") do
    local deviceId = tointeger(deviceIdStr)
    previousLights[deviceId] = GetDevice(deviceId)
      or {
        deviceId = deviceId,
        deviceName = "Unknown Device " .. deviceId,
        displayName = "Unknown Device " .. deviceId,
      }
  end

  local currentLights = ParseDeviceIdPropertyList("Convert Lights To Relays", function(deviceId, device)
    -- Remove any lights that are still present in the list, leaving us with only deleted lights.
    previousLights[deviceId] = nil
    return device
  end)
  if IsEmpty(currentLights) then
    persist:set(PERSIST_CONVERTED_LIGHTS, nil)
  else
    persist:set(PERSIST_CONVERTED_LIGHTS, table.concat(TableKeys(currentLights), ","))
  end

  -- Delete all removed lights
  for previousLightDeviceId, previousLightDevice in pairs(previousLights) do
    log:info("Removing relay connection for light %s", previousLightDevice.displayName)
    bindings:deleteBinding(NS_RELAY, previousLightDeviceId)
    UnregisterVariableListener(previousLightDeviceId, 1000)
  end

  -- Configure relay for all selected lights, by name, as Composer lists connections in the order they were made
  local lightIds = TableKeys(currentLights)
  table.sort(lightIds, function(a, b)
    local x, y = currentLights[a].displayName or "", currentLights[b].displayName or ""
    if x ~= y then
      return x < y
    end
    return a < b
  end)
  for _, lightDeviceId in ipairs(lightIds) do
    local lightDevice = currentLights[lightDeviceId]
    log:info("Configuring relay connection for light %s", lightDevice.displayName)
    local relayBinding =
      bindings:getOrAddDynamicBinding(NS_RELAY, lightDeviceId, "CONTROL", true, lightDevice.displayName, "RELAY")
    RFP[relayBinding.bindingId] = function(_, strCommand)
      if not licensed() then
        return
      end
      if strCommand == "OPEN" then
        if toboolean(C4:GetDeviceVariable(lightDeviceId, 1000)) then
          log:info("Relay open; triggering light %s state to OFF", lightDevice.displayName)
          SendToDevice(lightDeviceId, "OFF", {})
        end
      elseif strCommand == "CLOSE" then
        if not toboolean(C4:GetDeviceVariable(lightDeviceId, 1000)) then
          log:info("Relay close; triggering light %s state to ON", lightDevice.displayName)
          SendToDevice(lightDeviceId, "ON", {})
        end
      elseif strCommand == "TOGGLE" then
        if toboolean(C4:GetDeviceVariable(lightDeviceId, 1000)) then
          log:info("Relay toggle; triggering light %s state to OFF", lightDevice.displayName)
          SendToDevice(lightDeviceId, "OFF", {})
        else
          log:info("Relay toggle; triggering light %s state to ON", lightDevice.displayName)
          SendToDevice(lightDeviceId, "ON", {})
        end
      end
    end
    local isInitial = true
    local wasOn
    variableListeners.register(lightDeviceId, 1000, function(_, _, strValue)
      local isOn = toboolean(strValue)
      -- A light whose driver updated is heard again with the state it already had, which is no relay event.
      if isOn == wasOn then
        return
      end
      wasOn = isOn
      if not licensed() then
        isInitial = false
        return
      end
      if isOn then
        if not isInitial then
          log:info("Light %s state changed to ON", lightDevice.displayName)
          SendToProxy(relayBinding.bindingId, "CLOSED", {}, "NOTIFY")
        else
          SendToProxy(relayBinding.bindingId, "STATE_CLOSED", {}, "NOTIFY")
        end
      else
        if not isInitial then
          log:info("Light %s state changed to OFF", lightDevice.displayName)
          SendToProxy(relayBinding.bindingId, "OPENED", {}, "NOTIFY")
        else
          SendToProxy(relayBinding.bindingId, "STATE_OPENED", {}, "NOTIFY")
        end
      end
      isInitial = false
    end)
  end
end

--------------------------------------------------------------------------------
-- Action Handlers
--------------------------------------------------------------------------------

function EC.Hide_Lights_In_All_Rooms()
  log:trace("EC.Hide_Lights_In_All_Rooms()")
  if not licensed() then
    return
  end

  local lightDevices = ParseDeviceIdPropertyList("Convert Lights To Relays")
  if IsEmpty(lightDevices) then
    log:info("No lights selected")
    return
  end
  for roomId, roomName in pairs(C4:GetDevicesByC4iName("roomdevice.c4i") or {}) do
    for lightDeviceId, lightDevice in pairs(lightDevices) do
      log:info("Hiding light %s from room %s", lightDevice.deviceName, roomName)
      SendToDevice(
        roomId,
        "SET_DEVICE_HIDDEN_STATE",
        { PROXY_GROUP = "ALL", DEVICE_ID = lightDeviceId, IS_HIDDEN = true }
      )
    end
  end
end

function EC.Reset_Driver(params)
  log:trace("EC.Reset_Driver(%s)", params)
  if Select(params, "Are You Sure?") ~= "Yes" then
    return
  end
  log:print("Resetting driver to initial state")
  bindings:reset()
  persist:reset({ PERSIST_CONVERTED_LIGHTS })
  local resetValues = GetPropertyResetValues({})
  for propName, defaultValue in pairs(resetValues) do
    UpdateProperty(propName, defaultValue, true)
  end
  --#ifdef DRIVERCENTRAL
  UpdateProperty("Cloud Monitoring", "Enabled", true)
  --#endif
end

--#ifndef DRIVERCENTRAL
--------------------------------------------------------------------------------
-- Update Drivers
--------------------------------------------------------------------------------

--- Action: Update Drivers
function EC.Update_Drivers()
  log:trace("EC.Update_Drivers()")
  log:print("Updating drivers")
  UpdateDrivers(true)
end

--- Update the driver from the GitHub repository.
--- @param forceUpdate? boolean Force the update even if the driver is up to date (optional).
function UpdateDrivers(forceUpdate)
  log:trace("UpdateDrivers(%s)", forceUpdate)
  githubUpdater
    :updateAll(DRIVER_GITHUB_REPO, { "light_relay.c4z" }, Properties["Update Channel"] == "Prerelease", forceUpdate)
    :next(function(updatedDrivers)
      if not IsEmpty(updatedDrivers) then
        log:info("Updated driver(s): %s", table.concat(updatedDrivers, ","))
      else
        log:info("No driver updates available")
      end
    end, function(error)
      log:error("An error occurred updating drivers: %s", error)
    end)
end
--#endif
