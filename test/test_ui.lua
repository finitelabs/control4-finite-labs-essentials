-- The ui kit's driver side and the web tabs built on it: lib.ui.page-params, lib.ui.tab-properties, lib.ui.devices,
-- and the pages that embed the kit.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_ui.lua

local T = require("testlib")

require("c4_shim")

-- lib.ui.page-params: a web tab command's parameters, as lib/ui/page.js sends them with a newline every 76 characters.
do
  T.section("a web tab command's parameters, a newline every 76 characters")
  local pageParams = require("lib.ui.page-params")

  --- A command's parameters as page.js's encodeParams sends them.
  local function asPageSends(t)
    return { DATA = (C4:Base64Encode(JSON:encode(t)):gsub(string.rep(".", 76), "%0\n")) }
  end

  --- Text from every length of UTF-8, with what XML reads as markup.
  local TEXT = "caf\195\169 \230\151\165\230\156\172 \240\159\146\161 <a&b>"
  local LONG = string.rep("A long value. ", 200)

  local sent = asPageSends({ text = TEXT, long = LONG })
  T.truthy("the page's body is broken into lines", sent.DATA:find("\n", 1, true))
  local got = pageParams(sent)
  T.eq("text in every length of UTF-8 reads back", got.text, TEXT)
  T.eq("a long value reads back", got.long, LONG)
  T.eq("an unbroken body reads too", pageParams({ DATA = C4:Base64Encode(JSON:encode({ a = 1 })) }).a, 1)
  T.eq("no DATA reads as no parameters", next(pageParams({})), nil)
  T.eq("a body that is not base64 JSON reads as no parameters", next(pageParams({ DATA = "not base64 json" })), nil)
  T.eq("nor does JSON that is not an object", next(pageParams({ DATA = C4:Base64Encode("42") })), nil)
end

-- lib.ui.tab-properties: what a web tab is shown of driver.xml, the changes it may make and is refused, and the push
-- after a change made in Composer.
do
  require("drivers-common-public.global.handlers")

  local CONFIG = table.concat({
    "<properties>",
    "<property><name>Driver Version</name><type>STRING</type><readonly>true</readonly></property>",
    "<property><name>Log Level</name><type>DYNAMIC_LIST</type><items></items></property>",
    "<property><name>Offline Buffer &amp; Retry</name><type>LABEL</type><default>Offline Buffer &amp; Retry</default></property>",
    "<property><name>Mode</name><type>LIST</type><items><item>Auto</item><item>Fast &amp; loud</item><item>Off</item></items>",
    "<description>How it runs &amp; when.</description></property>",
    "<property><name>Retries</name><type>RANGED_INTEGER</type><minimum>0</minimum><maximum>10</maximum></property>",
    "<property><name>API Token</name><type>STRING</type><password>true</password></property>",
    "<property><name>Server</name><type>STRING</type></property>",
    "<property><name>Offset</name><type>RANGED_FLOAT</type><minimum>-1.5</minimum><maximum>1.5</maximum></property>",
    "</properties>",
  })

  function C4:GetDriverConfigInfo(section)
    if section == "config" then
      return CONFIG
    end
  end

  function C4:UpdateProperty(name, value)
    Properties[name] = value
  end

  Properties["Driver Version"], Properties["Log Level"], Properties.Mode = "20261109", "3 - Info", "Off"
  Properties.Retries, Properties["API Token"], Properties.Server, Properties.Offset = "3", "secret-token", "", "0"

  local log = require("lib.logging")
  local tabProperties = require("lib.ui.tab-properties")

  local function byName(list)
    local found = {}
    for _, property in ipairs(list) do
      found[property.name] = property
    end
    return found
  end

  T.section("list")
  local list = tabProperties:list()
  local shown = byName(list)
  T.eq("shows each property the tab can show, in driver.xml order", #list, 5)
  T.eq("first comes Driver Version", list[1].name, "Driver Version")
  T.truthy("Driver Version is read-only", shown["Driver Version"].readonly)
  T.eq("a property before the first label has no group", shown["Driver Version"].group, "")
  T.eq("a label's & is decoded", shown.Mode.group, "Offline Buffer & Retry")
  T.eq("a choice's & is decoded", shown.Mode.choices[2], "Fast & loud")
  T.eq("a description's & is decoded", shown.Mode.description, "How it runs & when.")
  T.eq("a list carries its current value", shown.Mode.value, "Off")
  T.eq("a ranged integer carries its minimum", shown.Retries.minimum, 0)
  T.eq("a ranged integer carries its maximum", shown.Retries.maximum, 10)
  T.eq("Log Level's choices are the logger's", #shown["Log Level"].choices, #log:getLogLevelNames())
  T.falsy("Log Level's own marker stays inside the library", shown["Log Level"].logLevels)
  T.falsy("a password is left out", shown["API Token"])
  T.falsy("a type the tab cannot edit is left out", shown.Offset)
  for _, property in ipairs(list) do
    T.check(property.name .. " carries no password", property.value ~= "secret-token")
  end

  T.section("set")
  local handled
  OPC.Mode = function(value)
    handled = value
  end
  T.eq("a listed choice is accepted", tabProperties:set("Mode", "Auto"), nil)
  T.eq("and is set", Properties.Mode, "Auto")
  T.eq("and its handler runs", handled, "Auto")
  T.eq("another choice is refused", tabProperties:set("Mode", "Slow"), "Mode has no choice Slow.")
  T.eq("and leaves the value", Properties.Mode, "Auto")
  T.eq("a whole number in range is accepted", tabProperties:set("Retries", "7"), nil)
  T.eq("and is set", Properties.Retries, "7")
  T.eq("4.0 is accepted", tabProperties:set("Retries", "4.0"), nil)
  T.eq("and set as 4", Properties.Retries, "4")
  T.eq(
    "a number past the maximum is refused",
    tabProperties:set("Retries", "11"),
    "Retries must be a whole number from 0 to 10."
  )
  T.eq("a fraction is refused", tabProperties:set("Retries", "2.5"), "Retries must be a whole number from 0 to 10.")
  T.eq("text is refused", tabProperties:set("Retries", "many"), "Retries must be a whole number from 0 to 10.")
  T.eq("Log Level takes one of the logger's levels", tabProperties:set("Log Level", log:getLogLevelNames()[1]), nil)
  T.eq("and no other", tabProperties:set("Log Level", "9 - Everything"), "Log Level has no choice 9 - Everything.")
  T.eq("a string takes any text", tabProperties:set("Server", "influx.example.invalid"), nil)
  T.eq(
    "a read-only property is refused",
    tabProperties:set("Driver Version", "1"),
    "The tab cannot set Driver Version."
  )
  T.eq("a password is refused", tabProperties:set("API Token", "x"), "The tab cannot set API Token.")
  T.eq("an unknown name is refused", tabProperties:set("Nope", "x"), "The tab cannot set Nope.")
  T.eq("a value that is not a string is refused", tabProperties:set("Server", 5), "The tab cannot set Server.")

  T.section("follow")
  local pushed = 0
  local order = {}
  OPC.Mode = function(value)
    order[#order + 1] = "handler"
    return "kept"
  end
  tabProperties:follow(function()
    pushed = pushed + 1
    order[#order + 1] = "push"
  end)
  T.eq("a change made in Composer still returns its handler's result", OPC.Mode("Off"), "kept")
  T.eq("its handler runs before the push", table.concat(order, ","), "handler,push")
  OPC.Server("influx.example.invalid")
  T.eq("a property with no handler of its own pushes too", pushed, 2)
  OPC.Driver_Version("1")
  T.eq("so does a read-only one, which only the driver changes", pushed, 3)
  T.falsy("a password gets no push", OPC.API_Token)

  T.section("serve")
  local sent = {}
  function C4:SendDataToUI(command, params)
    sent[#sent + 1] = { command = command, data = JSON:decode(params.json) }
  end
  --- A command's DATA as lib/ui/page.js sends it.
  local function page(params)
    return { DATA = C4:Base64Encode(JSON:encode(params)) }
  end
  tabProperties:serve()
  UIR._GET_PROPERTIES()
  T.eq("the card's ask is answered with PROPERTIES", sent[1].command, "PROPERTIES")
  T.eq("carrying the list, as one JSON parameter", #sent[1].data.properties, 5)
  sent = {}
  UIR._SET_PROPERTY(page({ property = "Mode", value = "Auto" }))
  T.eq("a change it can make is made", Properties.Mode, "Auto")
  T.eq("with nothing sent back", #sent, 0)
  UIR._SET_PROPERTY(page({ property = "Mode", value = "Slow" }))
  T.eq("a change it refuses goes back as PROPERTY_ERROR", sent[1].command, "PROPERTY_ERROR")
  T.eq("naming the property", sent[1].data.property, "Mode")
  T.eq("and why", sent[1].data.error, "Mode has no choice Slow.")
  sent = {}
  UIR._SET_PROPERTY({ DATA = "not base64 json" })
  T.eq("a body that does not decode is refused as no property", sent[1].data.error, "The tab cannot set nil.")

  T.section("The card follows the Support Code's window")
  do
    -- No secret in a test build, so the window's change is told directly.
    local code = require("lib.support-code")
    sent = {}
    code:_tell(true)
    T.eq("opening it sends the card its list", sent[1] and sent[1].command, "PROPERTIES")
    sent = {}
    code:_tell(false)
    T.eq("and so does the hour's end", sent[1] and sent[1].command, "PROPERTIES")
  end
end

-- lib.ui.devices: the variable browser's driver side. A driver and the proxies restating it as one entry, names made
-- unique in their room, the project's agents, entries left out, the order, a device's variables and their values cut
-- on a whole character, and the two commands serve answers.
do
  require("drivers-common-public.global.handlers")

  local agentsXml = "<systemitems></systemitems>"
  function C4:GetProjectItems(filter)
    if filter == "AGENTS" then
      return agentsXml
    end
    return ""
  end

  local sent = {}
  function C4:SendDataToUI(command, params)
    sent[#sent + 1] = { command = command, data = JSON:decode(params.json) }
  end

  local log = require("lib.logging")
  local Devices = require("lib.ui.devices")

  --- A command's DATA as lib/ui/page.js sends it.
  local function pageBody(params)
    return { DATA = C4:Base64Encode(JSON:encode(params)) }
  end

  --- @param devices table[]
  --- @return string[] names Each entry's room, a ">", and its name.
  local function labels(devices)
    local out = {}
    for _, d in ipairs(devices) do
      out[#out + 1] = d.roomName .. " > " .. d.name
    end
    return out
  end

  local function byId(devices, id)
    for _, d in ipairs(devices) do
      if d.id == id then
        return d
      end
    end
  end

  ShimSetDevices({
    [700] = {
      deviceName = "Light",
      roomName = "Hall",
      proxies = { [701] = true },
      variables = { ["1"] = { name = "OWN" } },
    },
    [701] = {
      deviceName = "Light",
      roomName = "Hall",
      driverFileName = "light_v2.c4i",
      proxies = { [702] = true },
      variables = { ["2"] = { name = "LEVEL", value = "40", type = "NUMBER" } },
    },
    [702] = {
      deviceName = "Light",
      roomName = "Hall",
      driverFileName = "button.c4i",
      variables = { ["3"] = { name = "X" } },
    },
    [710] = { deviceName = "Lamp", roomName = "attic", variables = { ["1"] = { name = "A" } } },
    [711] = { deviceName = "Lamp", roomName = "Attic", variables = { ["1"] = { name = "B" } } },
    [712] = { deviceName = "Lamp", roomName = "attic", variables = { ["1"] = { name = "C" } } },
    [713] = { deviceName = "lamp", roomName = "Attic", variables = { ["1"] = { name = "D" } } },
    [720] = { deviceName = "Nothing", roomName = "Attic" },
    [730] = {
      deviceName = "Panel",
      roomName = "Hall",
      proxies = { [731] = true },
      variables = { ["1"] = { name = "ARMED" } },
    },
    [731] = { deviceName = "Area 1", roomName = "Hall", variables = { ["1"] = { name = "STATE" } } },
    [740] = { deviceName = "zebra", roomName = "Hall", variables = { ["1"] = { name = "Z" } } },
    [741] = { deviceName = "Apple", roomName = "Hall", variables = { ["1"] = { name = "A" } } },
    [750] = { roomName = "Hall", variables = { ["9"] = { name = "N" } } },
  })

  T.section("list: entries")
  local devices = Devices.list()
  local light = byId(devices, 700)
  T.truthy("a driver and the proxies restating it are one entry", light)
  T.falsy("so the proxy has none of its own", byId(devices, 701))
  T.falsy("nor does a proxy of that proxy", byId(devices, 702))
  T.eq("the entry's members, by id", light.memberIds, { 700, 701, 702 })
  T.truthy("and it has variables", light.hasVariables)
  T.eq("an entry is in the Devices section", light.section, "Devices")
  T.truthy("a proxy named for itself stays its own entry", byId(devices, 731))
  T.eq("so its owner keeps only itself", byId(devices, 730).memberIds, { 730 })
  T.falsy("a device without variables is left out", byId(devices, 720))
  T.eq("a device without a name gets one", byId(devices, 750).name, "Device 750")

  T.section("list: names and order")
  T.eq("names that collide in a room get their id", byId(devices, 710).name, "Lamp (710)")
  T.eq("in the same room only", byId(devices, 711).name, "Lamp")
  T.eq("by room, then name, ignoring case, id breaking a tie", labels(devices), {
    "Attic > Lamp",
    "Attic > lamp",
    "attic > Lamp (710)",
    "attic > Lamp (712)",
    "Hall > Apple",
    "Hall > Area 1",
    "Hall > Device 750",
    "Hall > Light",
    "Hall > Panel",
    "Hall > zebra",
  })

  T.section("list: options")
  local all = Devices.list({ withoutVariables = true })
  T.eq("withoutVariables lists a device without variables too", byId(all, 720).hasVariables, false)
  T.eq("among the rest", #all, #devices + 1)
  local left = Devices.list({ exclude = { 740, 701 } })
  T.falsy("exclude leaves an entry out by its id", byId(left, 740))
  T.falsy("or by any member's id", byId(left, 700))
  T.eq("and keeps the rest", #left, #devices - 2)
  T.eq("an id given as text counts", #Devices.list({ exclude = { "740" } }), #devices - 1)

  T.section("list: agents")
  ShimSetDevices({
    [100] = { deviceName = "Lamp", roomName = "Office", variables = { ["1"] = { name = "A" } } },
    [100001] = { variables = { ["2301"] = { name = "GLOBAL_LIMIT", value = "90" } } },
  })
  -- 100001 is in the shim's GetDevices, so take it out of the project's devices and leave it to the agent lookup.
  local realGetDevices = C4.GetDevices
  function C4:GetDevices(filter)
    local found = realGetDevices(self, filter)
    found[100001] = nil
    return found
  end
  agentsXml = table.concat({
    "<systemitems>",
    "<item><id>100002</id><name>Scheduler</name><type>9</type>",
    "<subitems><item><id>9</id><name>A child</name></item></subitems></item>",
    "<item><id>100003</id><name>Announcements</name><type>9</type></item>",
    "<item><id>100004</id><name></name></item>",
    "</systemitems>",
  })
  local shimVariables = C4.GetDeviceVariables
  function C4:GetDeviceVariables(deviceId)
    if tonumber(deviceId) == 100002 then
      return { ["1"] = { name = "NEXT_EVENT", value = "07:00" } }
    end
    return shimVariables(self, deviceId)
  end
  devices = Devices.list()
  T.eq("agents follow the devices, in their own section", labels(devices), {
    "Office > Lamp",
    "Agents > Scheduler",
    "Agents > Variables",
  })
  T.eq("an agent's section is Agents", devices[2].section, "Agents")
  T.eq("an agent is its own only member", devices[2].memberIds, { 100002 })
  T.falsy("a child item is no agent", byId(devices, 9))
  T.falsy("an agent without variables is left out", byId(devices, 100003))
  all = Devices.list({ withoutVariables = true })
  T.eq("unless asked for", byId(all, 100003).hasVariables, false)
  T.falsy("an agent without a name is no agent", byId(all, 100004))
  agentsXml = "<systemitems><item><id>100002</id><name>Scheduler</name></item></systemitems>"
  T.truthy("one agent alone is read too", byId(Devices.list(), 100002))
  T.eq(
    "an agent left out by exclude",
    labels(Devices.list({ exclude = { 100002 } })),
    { "Office > Lamp", "Agents > Variables" }
  )
  ShimSetDevices({ [100] = { deviceName = "Lamp", roomName = "Office", variables = { ["1"] = { name = "A" } } } })
  T.falsy("Variables is listed only while it has variables", byId(Devices.list({ withoutVariables = true }), 100001))
  ShimSetDevices({
    [100] = { deviceName = "Lamp", roomName = "Office", variables = { ["1"] = { name = "A" } } },
    [100001] = { variables = { ["2301"] = { name = "GLOBAL_LIMIT", value = "90" } } },
  })
  C4.GetDevices = realGetDevices
  devices = Devices.list()
  T.eq("an agent the project already lists as a device is not listed twice", byId(devices, 100001).section, "Devices")
  T.eq("once", #devices, 3)
  local warned = 0
  log.warn = function()
    warned = warned + 1
  end
  function C4:GetProjectItems()
    error("no project")
  end
  T.eq("agents that cannot be read leave the devices", labels(Devices.list()), { " > Device 100001", "Office > Lamp" })
  T.eq("with a warning", warned, 1)
  log.warn = nil
  C4.GetDeviceVariables = shimVariables

  T.section("variables")
  ShimSetDevices({
    [700] = {
      deviceName = "Light",
      roomName = "Hall",
      proxies = { [701] = true },
      variables = {
        ["5"] = { name = "OWN", value = "on" },
        ["4"] = { name = "BRIGHT", value = "café", type = "STRING" },
      },
    },
    [701] = {
      deviceName = "Light",
      roomName = "Hall",
      driverFileName = "light_v2.c4i",
      variables = { ["2"] = { name = "LEVEL", value = "40", type = "NUMBER" }, ["3"] = { name = "EMPTY" } },
    },
  })
  local vars = Devices.variables("700")
  T.eq(
    "its own first, by name, then its proxy's",
    { vars[1].name, vars[2].name, vars[3].name, vars[4].name },
    { "BRIGHT", "OWN", "EMPTY", "LEVEL" }
  )
  T.eq("its own under Device", vars[1].section, "Device")
  T.eq("a proxy's under its .c4i", vars[3].section, "light_v2")
  T.eq("each names the member owning it", { vars[1].deviceId, vars[3].deviceId }, { 700, 701 })
  T.eq("with a numeric id", vars[4].id, 2)
  T.eq("a type is defaulted", vars[3].type, "STRING")
  T.eq("a value is kept as it is", vars[4].value, "40")
  T.eq("and a missing one stays missing", vars[3].value, nil)
  T.eq("an id that is not a number gives nothing", Devices.variables("x"), nil)
  T.eq("nor does none", Devices.variables(nil), nil)
  T.eq("an id not in the project gives no variables", Devices.variables(999), {})

  T.section("variables: values cut on a whole character")
  local cut = Devices.variables(700, { valueBytes = 4 })
  T.eq("a value that fits is kept", cut[2].value, "on")
  T.eq("a missing value is empty text", cut[3].value, "")
  T.eq("a character the cut splits is dropped", cut[1].value, "caf")
  local function cutTo(value, bytes)
    ShimSetDevices({ [1] = { deviceName = "T", variables = { ["1"] = { name = "V", value = value } } } })
    return Devices.variables(1, { valueBytes = bytes })[1].value
  end
  T.eq("a two-byte character split is dropped", cutTo("café!", 4), "caf")
  T.eq("and kept when it ends the cut", cutTo("café!", 5), "café")
  T.eq("a three-byte one split after one byte", cutTo("a日b", 2), "a")
  T.eq("or after two", cutTo("a日b", 3), "a")
  T.eq("kept whole", cutTo("a日b", 4), "a日")
  T.eq("a four-byte one split after three", cutTo("a💡b", 4), "a")
  T.eq("kept whole", cutTo("a💡b", 5), "a💡")
  T.eq("a number becomes text", cutTo(12345, 3), "123")

  T.section("serve")
  ShimSetDevices({
    [700] = {
      deviceName = "Light",
      roomName = "Hall",
      proxies = { [701] = true },
      variables = { ["1"] = { name = "OWN" } },
    },
    [701] = {
      deviceName = "Light",
      roomName = "Hall",
      driverFileName = "light_v2.c4i",
      variables = { ["2"] = { name = "LEVEL", value = "a long value" } },
    },
    [800] = { deviceName = "Self", roomName = "Hall", variables = { ["1"] = { name = "LOOK" } } },
  })
  function C4:GetProjectItems()
    return "<systemitems></systemitems>"
  end
  Devices.serve({ exclude = { 800 }, valueBytes = 6 })
  UIR._GET_DEVICES()
  T.eq("the list goes as DEVICES_DATA", sent[1].command, "DEVICES_DATA")
  T.eq("with the options applied", #sent[1].data.devices, 1)
  T.eq("each entry whole", sent[1].data.devices[1].memberIds, { 700, 701 })
  sent = {}
  UIR._GET_DEVICE_VARIABLES(pageBody({ deviceId = 700 }))
  T.eq("variables go as DEVICE_VARIABLES_DATA", sent[1].command, "DEVICE_VARIABLES_DATA")
  T.eq("naming the device as text", sent[1].data.deviceId, "700")
  T.eq("with its variables", #sent[1].data.variables, 2)
  T.eq("cut to the options' length", sent[1].data.variables[2].value, "a long")
  sent = {}
  UIR._GET_DEVICE_VARIABLES(pageBody({ deviceId = "nope" }))
  T.eq("an id that is not a number is still answered", sent[1].command, "DEVICE_VARIABLES_DATA")
  T.eq("with no device", sent[1].data.deviceId, "")
  T.eq("and no variables", sent[1].data.variables, {})
  sent = {}
  UIR._GET_DEVICE_VARIABLES({ DATA = "not base64 json" })
  T.eq("so is a body that does not decode", sent[1].data.deviceId, "")
  sent = {}
  UIR._GET_DEVICE_VARIABLES(pageBody({ deviceId = 999 }))
  T.eq("an id not in the project gets no variables", sent[1].data.variables, {})

  T.section("serve: wrap")
  local licensed, wrapped = false, 0
  Devices.serve({
    wrap = function(handler)
      wrapped = wrapped + 1
      return function(...)
        if licensed then
          return handler(...)
        end
      end
    end,
  })
  T.eq("wrap is given both handlers", wrapped, 2)
  sent = {}
  UIR._GET_DEVICES()
  UIR._GET_DEVICE_VARIABLES(pageBody({ deviceId = 700 }))
  T.eq("and stands in front of them", #sent, 0)
  licensed = true
  UIR._GET_DEVICES()
  UIR._GET_DEVICE_VARIABLES(pageBody({ deviceId = 700 }))
  T.eq(
    "passing them on when it lets them",
    { sent[1].command, sent[2].command },
    { "DEVICES_DATA", "DEVICE_VARIABLES_DATA" }
  )
  T.eq("without the other options", #sent[1].data.devices, 2)

  T.section("page.cut keeps every whole character that fits")
  local cut = require("lib.ui.page").cut
  T.eq("a two-byte character that fits stays", cut("a\195\169b", 3), "a\195\169")
  T.eq("a three-byte one too", cut("ab\226\130\172c", 5), "ab\226\130\172")
  T.eq("one cut through goes", cut("ab\226\130\172c", 4), "ab")
  T.eq("no limit, no cut", cut("abc", nil), "abc")
end

-- The web tabs built on lib/ui: a page that embeds the kit embeds its files, and each component's pair, at paths that
-- resolve; the kit's page.js breaks a command's base64 the way lib.ui.page-params reads it; style.css is the house base
-- by plain selector and the components' stylesheets style only their own .kit-* markup; and a page restyles no selector
-- the kit styles, since the kit's version is the house one.
do
  local ROOT = (debug.getinfo(1, "S").source:match("@(.*[/\\])") or "./") .. "../"
  local KIT = { "style.css", "page.js" }

  local function read(path)
    local fh = io.open(path, "r")
    if not fh then
      return nil
    end
    local body = fh:read("*a")
    fh:close()
    return body
  end

  T.section("page.js")
  local pageJs = read(ROOT .. "src/lib/ui/page.js") or ""
  T.contains("breaks the body every 76 characters", pageJs, '.replace(/.{76}/g, "$&\\n")')
  T.contains("sends it as the command's DATA", pageJs, "tParams: { DATA: encodeParams(params) }")

  T.section("style.css")
  -- The house base, by plain selector. Anything else in the kit is a component's own .kit-* markup.
  local BASE = {}
  for _, selector in ipairs({
    ":root",
    "*",
    "[hidden]",
    "body",
    ".nav",
    ".nav.multi",
    ".nav-tab",
    ".nav-tab:hover",
    ".nav-tab.active",
    ".nav-meta",
    ".panel",
    ".panel.active",
    "::-webkit-scrollbar",
    "::-webkit-scrollbar-track",
    "::-webkit-scrollbar-thumb",
    "::-webkit-scrollbar-thumb:hover",
    ".banner",
    ".banner.warn",
    ".banner.err",
    ".card",
    ".card h3",
    ".card h3 .count",
    ".btn",
    ".btn-primary",
    ".btn-primary:hover",
    ".btn-danger",
    ".btn-danger:hover",
    ".btn-secondary",
    ".btn-secondary:hover",
    ".btn-outline",
    ".btn-outline:hover",
    ".btn.danger",
    ".btn.danger:hover",
    ".btn-ghost",
    ".btn-ghost:hover",
    ".btn-sm",
    ".btn:disabled",
    ".btn:focus-visible",
    "label",
    "label.check",
    'input[type="text"]',
    'input[type="number"]',
    'input[type="password"]',
    'input[type="search"]',
    'input[type="url"]',
    "textarea",
    "select",
    "input:focus",
    "textarea:focus",
    "select:focus",
    "input:disabled",
    "textarea:disabled",
    "select:disabled",
    ".input-error",
    ".table-wrap",
    "table",
    "th",
    "td",
    "tbody tr:hover td",
    "tbody tr:last-child td",
    ".trunc",
    ".note",
    ".hint",
    ".empty",
    ".save-error",
    ".chip",
    ".chip-err",
    ".status-dot",
    ".status-ok",
    ".status-warn",
    ".status-none",
    ".seg",
    ".seg button",
    ".seg button:first-child",
    ".seg button.on",
    ".card h3 .btn",
    "input.sm",
    "select.sm",
    "textarea.sm",
    ".note code",
    ".hint code",
    ".mono",
    ".btn-link",
    ".btn-link:hover",
    ".input-valid",
    ".chip.blue",
    ".chip.green",
    ".chip.yellow",
    ".chip.purple",
    ".chip.gray",
    ".chip.red",
  }) do
    BASE[selector] = true
  end

  --- Each selector a stylesheet's rules name, @media blocks included, comments out.
  --- @param css string
  --- @return string[]
  local function selectors(css)
    local out = {}
    css = css:gsub("/%*.-%*/", ""):gsub("@keyframes[^{]*%b{}", "")
    css = css:gsub("@media[^{]*(%b{})", function(block)
      return block:sub(2, -2)
    end)
    for list in css:gmatch("([^{}]+){[^{}]*}") do
      for selector in list:gmatch("[^,]+") do
        selector = selector:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
        if selector ~= "" then
          out[#out + 1] = selector
        end
      end
    end
    return out
  end

  local KIT_CSS = {
    "style.css",
    "variables.css",
    "expressions.css",
    "collapse.css",
    "menu.css",
    "combobox.css",
    "color.css",
    "pickgrid.css",
  }
  local kitSelectors = {}
  -- The .kit-* class a rule is about: the last one its selector names.
  local subjects, clashes = {}, {}
  for _, name in ipairs(KIT_CSS) do
    local css = read(ROOT .. "src/lib/ui/" .. name)
    if css then
      local stray = {}
      for _, selector in ipairs(selectors(css)) do
        kitSelectors[selector] = name
        local subject
        for class in selector:gmatch("%.kit%-[%w%-]+") do
          subject = class
        end
        if subject then
          if subjects[subject] and subjects[subject] ~= name then
            clashes[#clashes + 1] = subject .. " in " .. subjects[subject] .. " and " .. name
          end
          subjects[subject] = subjects[subject] or name
        end
        local ok = selector:find("^%.kit%-") or (name == "style.css" and BASE[selector])
        if not ok then
          stray[#stray + 1] = selector
        end
      end
      T.eq(
        name .. " styles only " .. (name == "style.css" and "the house base and " or "") .. "its own .kit-* markup",
        stray,
        {}
      )
    end
  end

  T.eq("no two kit stylesheets style the same .kit-* class", clashes, {})

  T.section("pages")
  local listing = io.popen('find "' .. ROOT .. 'drivers" -path "*/www/html/*.html" 2>/dev/null')
  local pages = {}
  for path in listing:lines() do
    pages[#pages + 1] = path
  end
  listing:close()

  -- Each component's script comes with its stylesheet.
  local PAIRS = { ["variables.js"] = "variables.css", ["expressions.js"] = "expressions.css" }
  for _, name in ipairs({ "collapse", "menu", "combobox", "color", "pickgrid" }) do
    PAIRS[name .. ".js"] = name .. ".css"
  end

  local checked = 0
  for _, path in ipairs(pages) do
    local html = read(path) or ""
    local dir = path:match("^(.*/)")
    local embeds = {}
    for rel in html:gmatch("<!%-%-%s*#embed%s+(%S+)%s*%-%->") do
      local name = rel:match("src/lib/ui/([^/]+)$")
      if name then
        embeds[name] = rel
      end
    end
    if next(embeds) then
      checked = checked + 1
      local page = path:sub(#ROOT + 1)
      for _, name in ipairs(KIT) do
        T.truthy(page .. " embeds " .. name, embeds[name])
      end
      for name, rel in pairs(embeds) do
        T.truthy(page .. "'s " .. name .. " path resolves", read(dir .. rel))
      end
      for script, partner in pairs(PAIRS) do
        if embeds[script] then
          T.truthy(page .. " embeds " .. partner .. " with " .. script, embeds[partner])
        end
      end
      local copies = {}
      for style in html:gmatch("<style>(.-)</style>") do
        for _, selector in ipairs(selectors(style)) do
          -- A page's own tokens go in :root beside the kit's.
          if kitSelectors[selector] and selector ~= ":root" then
            copies[#copies + 1] = selector
          end
        end
      end
      T.eq(page .. " restyles nothing the kit styles", copies, {})
    end
  end
  print(checked .. " of " .. #pages .. " pages embed the kit")
end

T.finish()
