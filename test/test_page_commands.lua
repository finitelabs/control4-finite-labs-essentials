-- The channel between a web tab and its driver, through lib.ui.page and the page kit: the commands a page sends in,
-- and the values the driver pushes out.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_page_commands.lua

local T = require("testlib")

require("c4_shim")

-- A web tab's commands: the page breaks its base64 with newlines, and each driver takes them.
do
  local H = require("license_harness")

  local ROOT = (debug.getinfo(1, "S").source:match("@(.*[/\\])") or "./") .. "../"

  local function readFile(path)
    local fh = assert(io.open(ROOT .. path, "r"))
    local body = fh:read("*a")
    fh:close()
    return body
  end

  --- A command's parameters as the page's sendCommand sends them.
  local function asPageSends(t)
    local wrapped = C4:Base64Encode(JSON:encode(t)):gsub(string.rep(".", 76), "%0\n")
    return { DATA = wrapped }
  end

  local LONG = string.rep("A long request body. ", 500)

  local pushes = {}

  --- Loads a driver and records the config it pushes to the tab.
  local function load(driver)
    H.load(driver, H.LICENSED)
    pushes = {}
    function C4:SendDataToUI(command, params)
      pushes[#pushes + 1] = { command = command, params = params }
    end
  end

  --- The last config pushed, decoded.
  local function config()
    for i = #pushes, 1, -1 do
      if pushes[i].command == "CONFIG_DATA" then
        return JSON:decode(pushes[i].params.json)
      end
    end
    return {}
  end

  --- Text from every length of UTF-8, with what XML reads as markup.
  local TEXT = "caf\195\169 \230\151\165\230\156\172 \240\159\146\161 <a&b>"

  local function hasNode()
    local pipe = io.popen("command -v node 2>/dev/null")
    local found = pipe:read("*a") ~= ""
    pipe:close()
    return found
  end

  --- A command's parameters as the pages' sendCommand encodes them (lib/ui/page.js's encodeParams), run under node.
  --- @param driver string
  --- @param params table
  --- @return table tParams
  local function fromPage(driver, params)
    assert(readFile("drivers/" .. driver .. "/www/html/index.html"):find("src/lib/ui/page.js", 1, true), "no kit")
    local kit = readFile("src/lib/ui/page.js")
    local expression = assert(kit:match("function encodeParams%(params%) {%s*return (.-);%s*}"), "no encodeParams")
    local path = os.tmpname()
    local file = assert(io.open(path, "w"))
    file:write("const params = ", JSON:encode(params), ";\nprocess.stdout.write(", expression, ");\n")
    file:close()
    local pipe = io.popen(string.format("node '%s' 2>/dev/null", path))
    local data = pipe:read("*a")
    pipe:close()
    os.remove(path)
    return { DATA = data }
  end

  T.section("Each page breaks its base64, and each driver reads only through its helper")
  for _, driver in ipairs({ "network_requests", "variable_expressions" }) do
    local page = readFile("drivers/" .. driver .. "/www/html/index.html")
    local kit = readFile("src/lib/ui/page.js")
    local wraps = 'btoa(unescape(encodeURIComponent(JSON.stringify(params || {})))).replace(/.{76}/g, "$&\\n")'
    T.check(
      driver .. "'s page sends through lib/ui",
      page:find("<!-- #embed ../../../../src/lib/ui/page.js -->", 1, true) ~= nil
    )
    T.check("which wraps every 76 characters", kit:find(wraps, 1, true) ~= nil)
    local source = readFile("drivers/" .. driver .. "/driver.lua")
    T.check(driver .. "'s driver reads through its helper", not source:find("C4:Base64Decode(tParams.DATA", 1, true))
  end

  T.section("Network Requests saves a long body sent that way")
  do
    load("network_requests")
    UIR._SAVE_REQUEST(asPageSends({
      name = "Long",
      type = "http",
      method = "POST",
      url = "http://198.51.100.20/",
      body = LONG,
    }))
    local requests = config().requests or {}
    T.eq("it is saved", #requests, 1)
    T.eq("whole", requests[1].body, LONG)
  end

  T.section("Variable Expressions saves a long expression sent that way")
  do
    load("variable_expressions")
    UIR._SAVE_EXPRESSION(asPageSends({ name = "Long", mode = "string", template = LONG }))
    local expressions = config().expressions or {}
    T.eq("it is saved", #expressions, 1)
    T.eq("whole", expressions[1].template, LONG)
  end

  --- The entry of that name in a config's list.
  local function named(list, name)
    for _, entry in ipairs(list) do
      if entry.name == name then
        return entry
      end
    end
    return {}
  end

  T.section("Text outside Latin-1, sent through the pages' encodeParams in lib/ui/page.js")
  if hasNode() then
    load("network_requests")
    local request = fromPage("network_requests", {
      name = "Text",
      type = "http",
      method = "POST",
      url = "http://198.51.100.20/",
      body = TEXT,
    })
    T.check("the page encodes it", request.DATA ~= "")
    if request.DATA ~= "" then
      UIR._SAVE_REQUEST(request)
      T.eq("Network Requests stores it exactly", named(config().requests or {}, "Text").body, TEXT)
    end

    load("variable_expressions")
    local expression = fromPage("variable_expressions", { name = "Text", mode = "string", template = TEXT })
    T.check("the page encodes it", expression.DATA ~= "")
    if expression.DATA ~= "" then
      UIR._SAVE_EXPRESSION(expression)
      T.eq("Variable Expressions stores it exactly", named(config().expressions or {}, "Text").template, TEXT)
    end
  else
    print("SKIP: node not installed; the pages' own line was not run")
  end
end

-- What the tabs get pushed keeps its exact text: the socket reads a param like 12.50, 007 or false as a number or a
-- boolean, so each push goes through lib.ui.page as one JSON string, which the kit decodes for the page.
do
  local H = require("license_harness")

  local ROOT = (debug.getinfo(1, "S").source:match("@(.*[/\\])") or "./") .. "../"

  local function readFile(path)
    local fh = assert(io.open(ROOT .. path, "r"))
    local body = fh:read("*a")
    fh:close()
    return body
  end

  local function data(t)
    return { DATA = C4:Base64Encode(JSON:encode(t)) }
  end

  local pushes = {}

  --- Loads a driver and records what it pushes.
  local function load(driver)
    H.load(driver, H.LICENSED)
    function C4:SendDataToUI(command, params)
      pushes[#pushes + 1] = { command = command, params = params }
    end
  end

  --- The last push of a command, decoded, checking it was one JSON string param.
  local function pushed(command)
    for i = #pushes, 1, -1 do
      if pushes[i].command == command then
        local params = pushes[i].params
        T.eq(command .. " has only its JSON string", next(params, next(params)), nil)
        T.eq(command .. " sends it as a string", type(params.json), "string")
        return JSON:decode(params.json)
      end
    end
    T.check(command .. " was pushed", false)
    return {}
  end

  T.section("Network Requests")
  do
    load("network_requests")
    urlDo = function(_, _, _, _, callback)
      callback(nil, 200, {}, "007", nil)
    end
    UIR._SAVE_REQUEST(data({ name = "123", type = "http", method = "GET", url = "http://198.51.100.7/" }))
    UIR._RUN_REQUEST(data({ name = "123" }))
    local result = pushed("REQUEST_RESULT")
    T.eq("a response like a number keeps its text", result.response, "007")
    T.eq("a name like a number keeps its text", result.name, "123")

    UIR._SAVE_WEBHOOK(data({ name = "456" }))
    OnServerDataIn(1, "POST /456 HTTP/1.1\r\nContent-Length: 5\r\n\r\n12.50", "198.51.100.9")
    local webhook = pushed("WEBHOOK_RESULT")
    T.eq("a payload like a number keeps its text", webhook.payload, "12.50")
    T.eq("a webhook's name keeps its text", webhook.name, "456")

    UIR._GET_CONFIG()
    local config = pushed("CONFIG_DATA")
    T.eq("the config's requests come as a list, not as text", config.requests[1].name, "123")
    T.eq("with their booleans", config.requests[1].tlsVerify, false)
    T.eq("and the webhooks too", config.webhooks[1].name, "456")
  end

  T.section("Variable Expressions")
  do
    load("variable_expressions")
    UIR._SAVE_EXPRESSION(data({ name = "007", mode = "string", template = "72.50" }))
    local result = pushed("EXPRESSION_RESULT")
    T.eq("a result like a number keeps its text", result.result, "72.50")
    T.eq("a name like a number keeps its text", result.name, "007")
    T.eq("what it renders keeps its text", result.rendered, "72.50")

    UIR._EVAL_EXPRESSION(data({ id = "1", mode = "string", expression = "false" }))
    local preview = pushed("EVAL_RESULT")
    T.eq("a preview's result keeps its text", preview.result, "false")
    T.eq("and what it renders", preview.rendered, "false")
    T.eq("and what it substitutes", preview.substituted, "false")
  end

  T.section("Each page gets the object the driver sent")
  do
    local kit = readFile("src/lib/ui/page.js")
    T.check("the kit decodes the JSON string", kit:find("parseJson(params.json, {})", 1, true) ~= nil)
    for _, driver in ipairs({ "network_requests", "variable_expressions" }) do
      local page = readFile("drivers/" .. driver .. "/www/html/index.html")
      T.check(driver .. "'s page decodes nothing again", page:find("JSON.parse(", 1, true) == nil)
    end
  end
end

T.finish()
