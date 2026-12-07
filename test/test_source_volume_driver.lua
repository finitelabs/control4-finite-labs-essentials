-- The Source Volume driver: its groups, picked sources and programmed levels, how it reads its rooms, and its
-- DriverCentral license gate. The pure level tracker is in test_source_volume_tracker.lua.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_source_volume_driver.lua

local T = require("testlib")

require("c4_shim")

-- The Source Volume driver in its room: the levels it sends, the events it fires, Room Status and its variables,
-- across a restart.
do
  local H = require("license_harness")

  local ROOM = 19
  local COMPUTER = 9
  local AIRPLAY = 20
  local LIBRARY = 30
  local CLIENT = 100002
  local AMP = 100

  ShimSetDevices({
    [COMPUTER] = { deviceName = "Computer", driverFileName = "uibutton.c4i", roomId = ROOM },
    [AIRPLAY] = { deviceName = "AirPlay, Office", driverFileName = "airplay.c4i", roomId = ROOM },
    [LIBRARY] = {
      deviceName = "My Music",
      driverFileName = "media_service.c4i",
      protocol = { { driverFileName = "MyMusic.c4z" } },
    },
    [CLIENT] = { deviceName = "Digital Media", driverFileName = "digital_audio_client.c4i" },
  })

  --- The room's sources, as the room answers GET_WATCH_DEVICES and GET_LISTEN_DEVICES.
  local sourceLists = {
    GET_WATCH_DEVICES = "<sources>"
      .. "<source><id>4294966307</id><type>SPECIAL_VIDEO</type></source>"
      .. "<source><id>9</id><type>VIDEO_SELECTION</type></source>"
      .. "</sources>",
    GET_LISTEN_DEVICES = "<sources>"
      .. "<source><id>4294966298</id><type>SPECIAL_AUDIO</type></source>"
      .. "<source><id>4294966299</id><type>SPECIAL_AUDIO</type></source>"
      .. "<source><id>9</id><type>AUDIO_SELECTION</type></source>"
      .. "<source><id>20</id><type>AUDIO_SELECTION</type></source>"
      .. "<source><id>30</id><type>DIGITAL_AUDIO_SERVER</type></source>"
      .. "<source><id>100002</id><type>DIGITAL_AUDIO_CLIENT</type></source>"
      .. "</sources>",
  }

  --- Every device ID the driver has asked the controller about.
  local lookedUp = {}
  local realGetDevices = C4.GetDevices
  function C4:GetDevices(filter)
    for id in string.gmatch((filter or {}).DeviceIds or "", "([^,]+)") do
      lookedUp[id] = true
    end
    return realGetDevices(self, filter)
  end

  --- Each Source list as the driver last filled it: { list = "a,b", value = "a" }.
  local lists = {}
  function C4:UpdatePropertyList(name, list, value)
    lists[name] = { list = list, value = value }
  end

  local clock = 1800000000
  os.time = function()
    return clock
  end

  function C4:RoomGetId()
    return ROOM
  end

  local attribs = {}
  function C4:SetPropertyAttribs(name, value)
    attribs[name] = value
  end

  --- The room's variables, as Director holds them.
  local function setRoom(source, volume, overrides)
    local vars = {
      [1000] = tostring(source),
      [1010] = source == 0 and "0" or "1",
      [1011] = tostring(volume),
      [1015] = tostring(AMP),
      [1016] = "1",
      [1020] = "0",
    }
    for k, v in pairs(overrides or {}) do
      vars[k] = v
    end
    H.deviceVars[ROOM] = vars
  end

  --- Every level the driver sends lands in the effects as "set N".
  local function recordLevels()
    local real = C4.SendToDevice
    function C4:SendToDevice(id, cmd, params)
      if id == ROOM and cmd == "SET_VOLUME_LEVEL" then
        H.effects[#H.effects + 1] = "set " .. tostring(params.LEVEL)
        return
      end
      if id == ROOM and sourceLists[cmd] then
        return sourceLists[cmd]
      end
      return real(self, id, cmd, params)
    end
  end

  --- The levels sent and the events fired by `fn`, joined by "; " ("" for nothing).
  local function told(fn)
    local out = {}
    for line in (H.run(fn) .. "; "):gmatch("(.-); ") do
      if line:sub(1, 4) == "set " or line:sub(1, 6) == "event " then
        out[#out + 1] = line
      end
    end
    return table.concat(out, "; ")
  end

  --- Let `seconds` pass, with the driver's timers firing.
  local function wait(seconds)
    clock = clock + seconds
    ShimFireTimers()
  end

  --- The room changes, tells the driver, and settles.
  local function room(source, volume, overrides)
    return told(function()
      setRoom(source, volume, overrides)
      OnWatchedVariableChanged(ROOM, 1000, tostring(source))
      wait(2)
    end)
  end

  local function start(overrides)
    ShimPersistLand()
    local effects = told(function()
      H.load("source_volume", H.LICENSED, overrides)
      H.reads(1)
      wait(2)
    end)
    return effects
  end

  -- An earlier build's Source slot, which the first load moves into Group 1.
  local PICKS = { ["Source 1"] = "Computer (9)", ["Source 1 Volume"] = "60" }

  T.section("source_volume: a room on an unpicked source is left alone")
  setRoom(AIRPLAY, 35)
  recordLevels()
  T.eq("the first load", start(PICKS), "")
  T.eq("Room Status", Properties["Room Status"], "Not holding: AirPlay, Office is not picked")
  T.eq("Fixed Volume Active", Variables["Fixed Volume Active"], "0")
  T.eq("Saved Volume", tonumber(Variables["Saved Volume"]), -1)

  local REFRESH = " --  Refresh List"

  T.section("source_volume: each group's list checks its sources among the room's watch and listen sources, by name")
  T.eq("Group 1", lists["Group 1 Sources"].list, "(Select)," .. REFRESH .. ",[  ] AirPlay Office (20),[X] Computer (9)")
  T.eq("Group 1's value", lists["Group 1 Sources"].value, "(Select)")
  T.eq("Group 1 Volume", Properties["Group 1 Volume"], "60")
  T.eq(
    "Group 2",
    lists["Group 2 Sources"].list,
    "(Select)," .. REFRESH .. ",[  ] AirPlay Office (20),[  ] Computer (9)"
  )
  T.eq("the old Source 1 is cleared", Properties["Source 1"], "(Select)")

  T.section("source_volume: the room's special entries, such as Zones, are never looked up as devices")
  T.falsy("Zones", lookedUp["4294966298"])
  T.falsy("Now Playing", lookedUp["4294966299"])
  T.falsy("Screens & Lifts", lookedUp["4294966307"])
  T.falsy("the digital audio client", lookedUp["100002"])
  T.truthy("a real source is", lookedUp["20"])

  T.section("source_volume: each group shows once the one before it has a source, and the old slots never")
  T.eq("Group 1", attribs["Group 1 Sources"], 0)
  T.eq("Group 2", attribs["Group 2 Sources"], 0)
  T.eq("Group 2 Volume", attribs["Group 2 Volume"], 0)
  T.eq("Group 3", attribs["Group 3 Sources"], 1)
  T.eq("Group 8 Volume", attribs["Group 8 Volume"], 1)
  T.eq("Source 1", attribs["Source 1"], 1)
  T.eq("Source 8 Volume", attribs["Source 8 Volume"], 1)

  T.section("source_volume: the picked source sets its level, and AirPlay gets its level back")
  T.eq("the computer", room(COMPUTER, 35), "set 60; event Fixed Volume Set")
  T.eq("Room Status", Properties["Room Status"], "Holding 60 for Computer, will restore 35")
  T.eq("Fixed Volume Active", Variables["Fixed Volume Active"], "1")
  T.eq("Saved Volume", tonumber(Variables["Saved Volume"]), 35)
  T.truthy("the conditional", TC.FIXED_VOLUME_ACTIVE("FIXED_VOLUME_ACTIVE", { VALUE = "Active", LOGIC = "EQUAL" }))
  T.eq("the level arrives", room(COMPUTER, 60), "")
  T.eq("AirPlay", room(AIRPLAY, 60), "set 35; event Volume Restored")
  T.eq("the level arrives", room(AIRPLAY, 35), "")
  T.eq("Fixed Volume Active", Variables["Fixed Volume Active"], "0")
  T.eq("Saved Volume", tonumber(Variables["Saved Volume"]), -1)
  T.falsy("the conditional", TC.FIXED_VOLUME_ACTIVE("FIXED_VOLUME_ACTIVE", { VALUE = "Active", LOGIC = "EQUAL" }))

  T.section("source_volume: a restart under the picked source sends nothing and still restores")
  room(COMPUTER, 35)
  room(COMPUTER, 60)
  setRoom(COMPUTER, 60)
  ShimRestartDirector()
  local restartWrites = H.run(function()
    -- Director keeps the group's volume; the stored groups keep the source, so nothing moves again.
    T.eq("the restart", start({ ["Group 1 Volume"] = "60" }), "")
  end)
  T.falsy("the restart never writes -1 over Saved Volume", restartWrites:find("=-1", 1, true))
  T.eq("Fixed Volume Active", Variables["Fixed Volume Active"], "1")
  T.eq("Saved Volume", tonumber(Variables["Saved Volume"]), 35)
  T.eq("Room Status", Properties["Room Status"], "Holding 60 for Computer, will restore 35")
  T.eq("AirPlay", room(AIRPLAY, 60), "set 35; event Volume Restored")
  room(AIRPLAY, 35)

  T.section("source_volume: a level that doesn't arrive is sent once more, then reported")
  T.eq("the computer", room(COMPUTER, 35), "set 60; event Fixed Volume Set")
  T.eq(
    "3 seconds on",
    told(function()
      wait(3)
    end),
    "set 60"
  )
  T.eq(
    "3 more",
    told(function()
      wait(3)
    end),
    ""
  )
  T.eq("Room Status", Properties["Room Status"], "Volume 60 was sent but didn't arrive")
  T.eq("AirPlay: the room never left 35, so nothing is sent", room(AIRPLAY, 35), "event Volume Restored")
  T.eq("Room Status", Properties["Room Status"], "Not holding: AirPlay, Office is not picked")

  T.section("source_volume: a room whose volume can't be set to a level")
  T.eq("the computer", room(COMPUTER, 35, { [1016] = "0" }), "")
  T.eq("Room Status", Properties["Room Status"], "This room's volume can't be set to a level")
  room(AIRPLAY, 35)

  T.section("source_volume: Disable Volume Control changes nothing")
  ExecuteCommand("Disable Volume Control", {})
  T.eq("Volume Control", Properties["Volume Control"], "Disabled")
  T.eq("the computer", room(COMPUTER, 35), "")
  T.eq("Room Status", Properties["Room Status"], "Disabled")
  T.eq(
    "Enable Volume Control sets the level",
    told(function()
      ExecuteCommand("Enable Volume Control", {})
      wait(2)
    end),
    "set 60; event Fixed Volume Set"
  )
  T.eq(
    "a disable while it holds forgets the level from before",
    told(function()
      ExecuteCommand("Disable Volume Control", {})
    end),
    ""
  )
  T.eq("Saved Volume", tonumber(Variables["Saved Volume"]), -1)
  ExecuteCommand("Enable Volume Control", {})

  T.section("source_volume: a checked source no room lists any more stays checked, so it can be unchecked")
  sourceLists.GET_WATCH_DEVICES = "<sources></sources>"
  sourceLists.GET_LISTEN_DEVICES = "<sources><source><id>20</id><type>AUDIO_SELECTION</type></source></sources>"
  room(AIRPLAY, 35)
  room(COMPUTER, 35)
  room(AIRPLAY, 35)
  T.eq("Group 1", lists["Group 1 Sources"].list, "(Select)," .. REFRESH .. ",[  ] AirPlay Office (20),[X] Computer (9)")
  T.eq(
    "Group 2",
    lists["Group 2 Sources"].list,
    "(Select)," .. REFRESH .. ",[  ] AirPlay Office (20),[  ] Computer (9)"
  )

  T.section("source_volume: a room turned off under the picked source shows the level it keeps")
  room(COMPUTER, 35)
  room(COMPUTER, 60)
  T.eq("off", room(0, -1, { [1015] = "0" }), "")
  T.eq("Room Status", Properties["Room Status"], "Room is off, will restore 35")
  T.eq("Saved Volume", tonumber(Variables["Saved Volume"]), 35)
  T.eq("AirPlay", room(AIRPLAY, 60), "set 35; event Volume Restored")
  room(AIRPLAY, 35)

  T.section("source_volume: a room that is off")
  T.eq("off", room(0, -1), "")
  T.eq("Room Status", Properties["Room Status"], "Room is off")

  --- Director writes one room variable and tells the driver, with no time passing.
  local function write(id, value)
    H.deviceVars[ROOM][id] = tostring(value)
    OnWatchedVariableChanged(ROOM, id, tostring(value))
  end

  --- Only the read that follows a source or power change, before the room settles.
  local function quickRead()
    return told(function()
      ShimFireTimers("Switch")
    end)
  end

  T.section("source_volume: AirPlay taking over from the picked source gets its level back before the room settles")
  room(AIRPLAY, 35)
  room(COMPUTER, 35)
  room(COMPUTER, 60)
  -- AirPlay starts playing at the computer's 60 the moment Director selects it.
  write(1000, AIRPLAY)
  T.eq("read as soon as the switch is written", quickRead(), "set 35; event Volume Restored")
  T.eq("the level arrives and the room settles: nothing more", room(AIRPLAY, 35), "")

  T.section("source_volume: the picked source gets its level before the room settles")
  write(1000, COMPUTER)
  T.eq("read as soon as the switch is written", quickRead(), "set 60; event Fixed Volume Set")
  T.eq("the level arrives and the room settles: nothing more", room(COMPUTER, 60), "")

  T.section("source_volume: a level programming sets as the switch is written still wins")
  write(1000, AIRPLAY)
  write(1011, 25)
  T.eq("the quick read sees 25 and leaves it", quickRead(), "")
  T.eq("the room settles: nothing more", room(AIRPLAY, 25), "")
  T.eq("Saved Volume", tonumber(Variables["Saved Volume"]), -1)

  T.section("source_volume: a level programming sets just after the quick restore wins")
  room(COMPUTER, 25)
  room(COMPUTER, 60)
  write(1000, AIRPLAY)
  T.eq("the quick read puts 25 back", quickRead(), "set 25; event Volume Restored")
  write(1011, 30)
  T.eq(
    "programming's 30 lands, and 25 is never sent again",
    told(function()
      wait(2)
      wait(4)
      wait(4)
    end),
    ""
  )
  T.eq("Room Status", Properties["Room Status"], "Not holding: AirPlay, Office is not picked")

  T.section("source_volume: a room turning on is left to the settled read")
  room(COMPUTER, 30)
  room(COMPUTER, 60)
  room(0, -1)
  setRoom(AIRPLAY, 60)
  OnWatchedVariableChanged(ROOM, 1010, "1")
  OnWatchedVariableChanged(ROOM, 1000, tostring(AIRPLAY))
  T.eq("no quick read while the amplifier may be starting", quickRead(), "")
  T.eq(
    "the settled read puts 30 back",
    told(function()
      wait(2)
    end),
    "set 30; event Volume Restored"
  )
  room(AIRPLAY, 30)

  T.section("source_volume: a volume change alone waits for the room to settle")
  write(1011, 30)
  T.eq("no quick read", quickRead(), "")
  T.eq("no switch is pending", Timer.Switch, nil)
end

-- The Source Volume driver's volume groups: the old Source slots moved into groups, each group's checkbox list of
-- every room's sources as Room > Name, by room and name, checking and unchecking, any
-- number of sources at one level, and a room that joins another room's session.
do
  -- The part above left its driver's timers running, its groups and state in persist and its devices in lib.utils'
  -- cache; this part starts from none, as its own file did.
  KillAllTimers()
  ShimPersistLand()
  C4:PersistDeleteValue("VolumeGroups")
  C4:PersistDeleteValue("VolumeState")
  T.unload("^lib%.persist$", "^lib%.utils$")
  local H = require("license_harness")

  local KITCHEN = 19
  local LIVING = 41
  local OFFICE = 42
  local COMPUTER = 9
  local BRIDGE_LIVING = 50
  local BRIDGE_OFFICE = 51
  local TURNTABLE = 52
  local FIRST_SPEAKER = 60
  local SPEAKERS = 10

  local devices = {
    [KITCHEN] = { deviceName = "Kitchen", driverFileName = "roomdevice.c4i" },
    [LIVING] = { deviceName = "Living Room", driverFileName = "roomdevice.c4i" },
    [OFFICE] = { deviceName = "Office", driverFileName = "roomdevice.c4i" },
    [COMPUTER] = { deviceName = "Computer", driverFileName = "uibutton.c4i", roomId = KITCHEN, roomName = "Kitchen" },
    [BRIDGE_LIVING] = {
      deviceName = "Share Bridge",
      driverFileName = "airplay.c4i",
      roomId = LIVING,
      roomName = "Living Room",
    },
    [BRIDGE_OFFICE] = {
      deviceName = "Share Bridge",
      driverFileName = "airplay.c4i",
      roomId = OFFICE,
      roomName = "Office",
    },
    [TURNTABLE] = { deviceName = "Turntable", driverFileName = "receiver.c4i", roomId = OFFICE, roomName = "Office" },
  }
  for i = 0, SPEAKERS - 1 do
    devices[FIRST_SPEAKER + i] =
      { deviceName = "Speaker " .. (i + 1), driverFileName = "speaker.c4i", roomId = LIVING, roomName = "Living Room" }
  end
  ShimSetDevices(devices)
  H.rooms = { [KITCHEN] = "Kitchen", [LIVING] = "Living Room", [OFFICE] = "Office" }

  --- A listen list holding these source ids.
  local function listen(ids)
    local out = { "<sources>" }
    for _, id in ipairs(ids) do
      out[#out + 1] = string.format("<source><id>%d</id><type>AUDIO_SELECTION</type></source>", id)
    end
    out[#out + 1] = "</sources>"
    return table.concat(out)
  end

  --- Each room's answer to GET_LISTEN_DEVICES. No room has watch sources.
  local listenLists = {
    [KITCHEN] = listen({ COMPUTER }),
    [LIVING] = listen({ BRIDGE_LIVING, COMPUTER }),
    [OFFICE] = listen({ BRIDGE_OFFICE }),
  }

  local lists = {}
  function C4:UpdatePropertyList(name, list, value)
    lists[name] = { list = list, value = value }
    Properties[name] = value
  end

  local clock = 1800000000
  os.time = function()
    return clock
  end

  function C4:RoomGetId()
    return KITCHEN
  end

  local attribs = {}
  function C4:SetPropertyAttribs(name, value)
    attribs[name] = value
  end

  local real = C4.SendToDevice
  function C4:SendToDevice(id, cmd, params)
    if id == KITCHEN and cmd == "SET_VOLUME_LEVEL" then
      H.effects[#H.effects + 1] = "set " .. tostring(params.LEVEL)
      return
    end
    if cmd == "GET_WATCH_DEVICES" then
      return "<sources></sources>"
    end
    if cmd == "GET_LISTEN_DEVICES" then
      return listenLists[id] or "<sources></sources>"
    end
    return real(self, id, cmd, params)
  end

  local function setRoom(source, volume)
    H.deviceVars[KITCHEN] = {
      [1000] = tostring(source),
      [1010] = source == 0 and "0" or "1",
      [1011] = tostring(volume),
      [1015] = "100",
      [1016] = "1",
      [1020] = "0",
    }
  end

  local function wait(seconds)
    clock = clock + seconds
    ShimFireTimers()
  end

  --- The levels sent and the events fired by `fn`, joined by "; ".
  local function told(fn)
    local out = {}
    for line in (H.run(fn) .. "; "):gmatch("(.-); ") do
      if line:sub(1, 4) == "set " or line:sub(1, 6) == "event " then
        out[#out + 1] = line
      end
    end
    return table.concat(out, "; ")
  end

  local function room(source, volume)
    return told(function()
      setRoom(source, volume)
      OnWatchedVariableChanged(KITCHEN, 1000, tostring(source))
      wait(2)
    end)
  end

  --- Pick an option in a group's list, as Composer does.
  local function pick(group, option)
    local name = "Group " .. group .. " Sources"
    Properties[name] = option
    OnPropertyChanged(name)
    wait(2)
  end

  local REFRESH = " --  Refresh List"
  local HEAD = "(Select)," .. REFRESH .. ","

  setRoom(0, 35)
  ShimPersistLand()
  H.run(function()
    H.load("source_volume", H.LICENSED, {
      ["Source 1"] = "Kitchen > Computer (9)",
      ["Source 1 Volume"] = "60",
      ["Source 2"] = "Share Bridge (50)",
      ["Source 2 Volume"] = "40",
      ["Source 3"] = "Share Bridge (51)",
      ["Source 3 Volume"] = "60",
      ["Source 4"] = "Kitchen > Computer (9)",
      ["Source 4 Volume"] = "30",
    })
    H.reads(1)
    wait(2)
  end)

  T.section("source_volume: the old Source slots move into one group per level, in slot order")
  T.eq("Group 1 Volume", Properties["Group 1 Volume"], "60")
  T.eq(
    "Group 1",
    lists["Group 1 Sources"].list,
    HEAD .. "[X] Kitchen > Computer (9),[  ] Living Room > Share Bridge (50),[X] Office > Share Bridge (51)"
  )
  T.eq("Group 2 Volume", Properties["Group 2 Volume"], "40")
  T.eq(
    "Group 2",
    lists["Group 2 Sources"].list,
    HEAD .. "[  ] Kitchen > Computer (9),[X] Living Room > Share Bridge (50),[  ] Office > Share Bridge (51)"
  )
  T.eq("Group 3 is shown, empty", attribs["Group 3 Sources"], 0)
  T.eq("Group 4 is hidden", attribs["Group 4 Sources"], 1)
  T.eq("a source in two slots keeps its first level", Properties["Group 3 Volume"], "50")
  T.eq("the slots are cleared", Properties["Source 4"] .. " " .. Properties["Source 4 Volume"], "(Select) 50")
  T.eq("the slots are hidden", attribs["Source 1"], 1)

  T.section("source_volume: a room that joins another room's session sets that source's group volume")
  room(TURNTABLE, 35)
  T.eq("the kitchen joins the living room's Share Bridge", room(BRIDGE_LIVING, 35), "set 40; event Fixed Volume Set")
  T.eq("Room Status", Properties["Room Status"], "Holding 40 for Share Bridge, will restore 35")
  room(BRIDGE_LIVING, 40)
  T.eq("the office's Share Bridge, in Group 1", room(BRIDGE_OFFICE, 40), "set 60; event Fixed Volume Set")
  room(BRIDGE_OFFICE, 60)
  T.eq("off", room(0, -1), "")

  T.section("source_volume: a restart moves nothing again")
  ShimRestartDirector()
  ShimPersistLand()
  H.run(function()
    H.load("source_volume", H.LICENSED, {
      ["Source 1"] = "Turntable (52)",
      ["Group 1 Volume"] = "60",
      ["Group 2 Volume"] = "40",
    })
    H.reads(1)
    wait(2)
  end)
  T.eq(
    "Group 1",
    lists["Group 1 Sources"].list,
    HEAD .. "[X] Kitchen > Computer (9),[  ] Living Room > Share Bridge (50),[X] Office > Share Bridge (51)"
  )

  T.section("source_volume: picking a source checks it, and picking it again unchecks it")
  pick(1, "[  ] Living Room > Share Bridge (50)")
  T.eq("Group 1's value goes back", lists["Group 1 Sources"].value, "(Select)")
  T.eq(
    "checked in Group 1",
    lists["Group 1 Sources"].list,
    HEAD .. "[X] Kitchen > Computer (9),[X] Living Room > Share Bridge (50),[X] Office > Share Bridge (51)"
  )
  T.eq(
    "and out of Group 2",
    lists["Group 2 Sources"].list,
    HEAD .. "[  ] Kitchen > Computer (9),[  ] Living Room > Share Bridge (50),[  ] Office > Share Bridge (51)"
  )
  T.eq("Group 3 hides behind the empty Group 2", attribs["Group 3 Sources"], 1)
  T.eq("now at Group 1's level", room(BRIDGE_LIVING, 35), "set 60; event Fixed Volume Set")
  room(BRIDGE_LIVING, 60)
  T.eq(
    "unchecking the source that plays puts the level back",
    told(function()
      pick(1, "[X] Living Room > Share Bridge (50)")
    end),
    "set 35; event Volume Restored"
  )
  room(BRIDGE_LIVING, 35)
  T.eq("Room Status", Properties["Room Status"], "Not holding: Share Bridge is not picked")

  T.section("source_volume: one group holds any number of sources at one level")
  local speakers = {}
  for i = 0, SPEAKERS - 1 do
    speakers[#speakers + 1] = FIRST_SPEAKER + i
  end
  listenLists[LIVING] = listen({ BRIDGE_LIVING, COMPUTER, unpack(speakers) })
  pick(2, REFRESH)
  for i = 1, SPEAKERS do
    pick(2, "[  ] Living Room > Speaker " .. i .. " (" .. (FIRST_SPEAKER + i - 1) .. ")")
  end
  T.eq("Group 2 checks all ten", select(2, lists["Group 2 Sources"].list:gsub("%[X%]", "")), SPEAKERS)
  room(BRIDGE_LIVING, 35)
  T.eq(
    "the tenth speaker plays at Group 2's level",
    room(FIRST_SPEAKER + SPEAKERS - 1, 35),
    "set 40; event Fixed Volume Set"
  )
  room(FIRST_SPEAKER + SPEAKERS - 1, 40)
  T.eq("and so does the first", room(FIRST_SPEAKER, 40), "event Fixed Volume Set")
  T.eq("Room Status", Properties["Room Status"], "Holding 40 for Speaker 1, will restore 35")

  T.section("source_volume: Refresh List shows a source added to another room")
  listenLists[OFFICE] = listen({ BRIDGE_OFFICE, TURNTABLE })
  pick(3, REFRESH)
  T.eq("Group 3's value goes back", lists["Group 3 Sources"].value, "(Select)")
  T.truthy("the turntable", lists["Group 3 Sources"].list:find("[  ] Office > Turntable (52)", 1, true))
end

-- The Source Volume's DriverCentral license gate, with the real cloud client (license_harness.lua).
do
  local H = require("license_harness")

  local ROOM = 19

  function C4:RoomGetId()
    return ROOM
  end

  local clock = 1800000000
  os.time = function()
    return clock
  end

  local function setRoom(source, volume)
    H.deviceVars[ROOM] = {
      [1000] = tostring(source),
      [1010] = "1",
      [1011] = tostring(volume),
      [1015] = "100",
      [1016] = "1",
      [1020] = "0",
    }
  end

  local function settle()
    OnWatchedVariableChanged(ROOM, 1000, H.deviceVars[ROOM][1000])
    clock = clock + 2
    ShimFireTimers()
  end

  setRoom(20, 35)

  H.standardChecks(
    "source_volume",
    { ["Source 1"] = "Computer (9)", ["Source 1 Volume"] = "60" },
    {
      {
        "the room switching to the picked source and back",
        function()
          setRoom(9, 35)
          settle()
          setRoom(9, 60)
          settle()
          setRoom(20, 60)
          settle()
        end,
      },
    },
    "Ready",
    nil,
    function()
      setRoom(20, 35)
    end
  )
end

T.finish()
