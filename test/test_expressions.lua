-- lib/expressions.lua and lib/expression-sandbox.lua: PARAM{} tokens, evaluation and its errors, what the sandbox
-- reaches, watches, and the sandbox's limits on time and memory.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_expressions.lua

local T = require("testlib")

require("c4_shim")

-- Tests for lib/expressions.lua and lib/expression-sandbox.lua: PARAM{} tokens,
-- evaluation and its errors, what the sandbox reaches, debounced and ref-counted
-- watches, a device leaving the project, and waiting for a variable another driver
-- hasn't added yet.
do
  local Expressions = require("lib.expressions")
  local sandbox = require("lib.expression-sandbox")

  local listens, stops = {}, {}
  local realListen, realStop = C4.RegisterVariableListener, C4.UnregisterVariableListener
  function C4:RegisterVariableListener(deviceId, variableId)
    listens[#listens + 1] = deviceId .. ":" .. variableId
    return realListen(self, deviceId, variableId)
  end
  function C4:UnregisterVariableListener(deviceId, variableId)
    stops[#stops + 1] = deviceId .. ":" .. variableId
    return realStop(self, deviceId, variableId)
  end

  local function count(list, wanted)
    local n = 0
    for _, item in ipairs(list) do
      if item == wanted then
        n = n + 1
      end
    end
    return n
  end

  local function setDevices()
    ShimSetDevices({
      [100] = {
        deviceName = "Battery",
        roomName = "Garage",
        variables = {
          ["1001"] = { name = "LEVEL", value = "42", type = "NUMBER" },
          ["1002"] = { name = "STATE", value = "Charging", type = "STRING" },
          ["1003"] = { name = "STATUS", value = '{"battery":{"pct":87}}', type = "STRING" },
        },
      },
      [200] = {
        deviceName = "Meter",
        roomName = "Garage",
        variables = { ["7"] = { name = "WATTS", value = "1500" } },
      },
      [300] = { deviceName = "Empty", roomName = "Attic" },
      [100001] = { variables = { ["2301"] = { name = "GLOBAL_LIMIT", value = "90" } } },
    })
  end

  --- An engine over a table of expressions, counting recomputes per name.
  local function newEngine(expressions)
    local recomputed = {}
    return Expressions:new({
      getExpressions = function()
        return expressions
      end,
      recompute = function(name)
        recomputed[name] = (recomputed[name] or 0) + 1
      end,
    }),
      recomputed
  end

  setDevices()

  T.section("Tokens")
  local refs, missing = Expressions.references("PARAM{100,1001} + PARAM{ 100 , STATE } + PARAM{200,NOPE}")
  T.eq("a numeric and a named token resolve", #refs, 2)
  T.eq("the numeric one keeps its id", refs[1].variableId, 1001)
  T.eq("the named one finds its id, spaces and all", refs[2].variableId, 1002)
  T.eq("one by a name the device lacks is missing", #missing, 1)
  T.eq("and names what it wanted", missing[1].variable, "NOPE")
  T.eq("a token not listed yet has an id if it's numeric", #Expressions.references("PARAM{200,99}"), 1)
  T.eq("and is still missing", #select(2, Expressions.references("PARAM{200,99}")), 1)

  local text, problem = Expressions.substitute("PARAM{100,LEVEL}% and PARAM{100,1002}")
  T.eq("values replace the tokens", text, "42% and Charging")
  T.eq("with no problem", problem, nil)
  T.contains("a token renders as its names", Expressions.render("PARAM{100,1001}"), "LEVEL]")
  local function bracket(value)
    return "<" .. value .. ">"
  end
  T.eq(
    "a format reads each value, and the text around them stays",
    Expressions.substitute("PARAM{100,LEVEL}% and PARAM{100,1002}", "string", bracket),
    "<42>% and <Charging>"
  )
  text, problem = Expressions.substitute("1 PARAM{200,NOPE}", "string", bracket)
  T.eq("a missing value isn't formatted", text, "1 ERROR_VARIABLE_NOT_FOUND")
  T.truthy("and is still the problem", problem ~= nil)

  T.section("Evaluation")
  T.eq("an equation gives a number", Expressions.evaluate("equation", "PARAM{100,LEVEL} * 2").result, 84)
  T.eq("a condition gives true or false", Expressions.evaluate("condition", "PARAM{100,LEVEL} < 50").result, true)
  T.eq("and false counts as a result", Expressions.evaluate("condition", "PARAM{100,LEVEL} > 50").result, false)
  T.eq("a string is its substitution", Expressions.evaluate("string", "at PARAM{100,LEVEL}").result, "at 42")
  T.eq("a value can be a number", Expressions.evaluate("value", "PARAM{100,LEVEL} / 4").result, 10.5)
  T.eq("or text", Expressions.evaluate("value", 'round(PARAM{100,LEVEL} / 4) .. "%"').result, "11%")
  T.eq(
    "which a comparison can pick",
    Expressions.evaluate("value", 'PARAM{100,LEVEL} > 40 and "High" or "Low"').result,
    "High"
  )
  T.eq(
    "a variable in quotes is written into the text",
    Expressions.evaluate("value", '"PARAM{100,LEVEL}" .. 1').result,
    "421"
  )
  T.eq("a global variable's agent reads too", Expressions.evaluate("equation", "PARAM{100001,GLOBAL_LIMIT}").result, 90)
  T.eq("Essentials' helpers work", Expressions.evaluate("equation", "round(c2f(PARAM{100,LEVEL} - 42), 1)").result, 32)
  T.eq(
    "json() reads a variable's JSON",
    Expressions.evaluate("equation", 'json(PARAM{100,STATUS}, "$.battery.pct") + 1').result,
    88
  )

  local evaluation = Expressions.evaluate("equation", "PARAM{100,LEVEL} +")
  T.contains("a syntax error says so", evaluation.error, "compile error")
  T.eq("and has no result", evaluation.result, nil)
  T.contains("a runtime error says so", Expressions.evaluate("equation", "nothing.here").error, "runtime error")
  T.contains(
    "a missing device is named",
    Expressions.evaluate("equation", "PARAM{999,LEVEL} + 1").error,
    "device 999 not found"
  )
  T.contains(
    "a device with no such variable is told apart",
    Expressions.evaluate("equation", "PARAM{100,NOPE} + 1").error,
    "variable NOPE not found on device 100"
  )
  T.contains(
    "so is one on a device with no variables at all",
    Expressions.evaluate("equation", "PARAM{300,NOPE}").error,
    "variable NOPE not found on device 300"
  )
  T.contains(
    "a device that isn't a number is missing",
    Expressions.evaluate("string", "PARAM{abc,X}").error,
    "device abc"
  )
  T.contains(
    "the text marks what's missing",
    Expressions.evaluate("equation", "PARAM{999,LEVEL} + 1").substituted,
    "ERROR_VARIABLE_NOT_FOUND"
  )
  T.contains(
    "an equation that isn't a number says so",
    Expressions.evaluate("equation", '"text"').error,
    "not a number (got string)"
  )
  T.contains(
    "a condition that isn't true or false says so",
    Expressions.evaluate("condition", "1").error,
    "not a boolean (got number)"
  )
  T.eq(
    "a value that is true or false says so",
    Expressions.evaluate("value", "PARAM{100,LEVEL} > 40").error,
    "result is not a number or text (got boolean)"
  )
  T.eq(
    "and so does one that is nothing",
    Expressions.evaluate("value", "nil").error,
    "result is not a number or text (got nil)"
  )

  T.section("round")
  for _, case in ipairs({
    { "2.5", 3 },
    { "-2.5", -3 },
    { "2.4", 2 },
    { "-2.4", -2 },
    { "0.5", 1 },
    { "-0.5", -1 },
    { "2.25, 1", 2.3 },
    { "-2.25, 1", -2.3 },
    { "1234, -2", 1200 },
    { "0.145, 2", 0.15 },
    { "-0.145, 2", -0.15 },
    { "1.005, 2", 1.01 },
    { "1234567890123456", 1234567890123456 },
    { "12345678901234.56, 2", 12345678901234.56 },
    { "100000000000000.5", 100000000000001 },
    { "10000000000000.25, 1", 10000000000000.3 },
  }) do
    T.eq("round(" .. case[1] .. ")", Expressions.evaluate("equation", "round(" .. case[1] .. ")").result, case[2])
  end
  T.eq("what rounds to zero is 0, not -0", tostring(Expressions.evaluate("equation", "round(-0.4)").result), "0")
  T.eq("and to places too", tostring(Expressions.evaluate("equation", "round(-0.04, 1)").result), "0")
  local misses = {}
  for hundredths = 5, 995, 10 do
    for _, sign in ipairs({ 1, -1 }) do
      local half = sign * hundredths / 1000
      local want = sign * (hundredths + 5) / 1000
      local got = Expressions.evaluate("equation", string.format("round(%.3f, 2)", half)).result
      if math.abs(got - want) > 1e-9 then
        misses[#misses + 1] = string.format("%.3f gave %s", half, tostring(got))
      end
    end
  end
  T.eq("every two-place half from 0.005 to 0.995 rounds away from zero", table.concat(misses, ", "), "")

  T.section("A value can't become code")
  -- A value that ran as code would hang here, not fail, so a hook turns that into an error.
  local function guarded(fn)
    debug.sethook(function()
      error("a value ran as code")
    end, "", 50000000)
    local a, b = fn()
    debug.sethook()
    return a, b
  end
  local LOOP = '"..(function() while true do end end)().."'
  local RUNS = "(function() return 1 end)()"
  local valueDevices = {
    [800] = {
      deviceName = "Values",
      variables = {
        ["1"] = { name = "LOOP", value = LOOP },
        ["2"] = { name = "EXIT", value = "os.exit()" },
        ["3"] = { name = "OBRIEN", value = "O'Brien" },
        ["4"] = { name = "SLASH", value = 'a"b\\c' },
        ["5"] = { name = "TEXT", value = "On" },
        ["6"] = { name = "NUM", value = "7" },
        ["7"] = { name = "FLOAT", value = "2.5" },
        ["8"] = { name = "YES", value = "true" },
        ["9"] = { name = "NO", value = "false" },
        ["10"] = { name = "LINES", value = "one\ntwo\rthree" },
        ["11"] = { name = "CONTROL", value = "a\1b\0c" },
        ["12"] = { name = "BACKSLASH", value = "ends\\" },
        ["13"] = { name = "RUNS", value = RUNS },
        ["14"] = { name = "CLOSES", value = "a]]..os.exit()..[[b" },
        ["15"] = { name = "EMPTY", value = "" },
        ["16"] = { name = "NAN", value = "nan" },
        ["17"] = { name = "NANCAP", value = "NaN" },
        ["18"] = { name = "INF", value = "inf" },
        ["19"] = { name = "INFCAP", value = "INF" },
        ["20"] = { name = "INFINITY", value = "Infinity" },
        ["21"] = { name = "NEGINF", value = "-inf" },
      },
    },
  }
  ShimSetDevices(valueDevices)
  local function condition(template)
    return guarded(function()
      local evaluated = Expressions.evaluate("condition", template)
      return evaluated.result, evaluated.error
    end)
  end
  for _, case in ipairs({
    { "a value that breaks out of a string, unquoted", "PARAM{800,LOOP} == '" .. LOOP .. "'" },
    { "and quoted", '"PARAM{800,LOOP}" == \'' .. LOOP .. "'" },
    { "and in single quotes", "'PARAM{800,LOOP}' == '" .. LOOP .. "'" },
    { "a value that calls os.exit, unquoted", 'PARAM{800,EXIT} == "os.exit()"' },
    { "and quoted", '"PARAM{800,EXIT}" == "os.exit()"' },
    { "a value with an apostrophe, unquoted", 'PARAM{800,OBRIEN} == "O\'Brien"' },
    { "and in double quotes", '"PARAM{800,OBRIEN}" == "O\'Brien"' },
    { "and in single quotes", "'PARAM{800,OBRIEN}' == \"O'Brien\"" },
    { "a value with a quote and a backslash, unquoted", [[PARAM{800,SLASH} == 'a"b\\c']] },
    { "and in double quotes", [["PARAM{800,SLASH}" == 'a"b\\c']] },
    { "and in single quotes", [['PARAM{800,SLASH}' == 'a"b\\c']] },
    { "a value that ends in a backslash stays inside its quotes", [["PARAM{800,BACKSLASH}" == 'ends\\']] },
    { "newlines stay in the text", [["PARAM{800,LINES}" == "one\ntwo\rthree"]] },
    { "and every other control character", [[#"PARAM{800,CONTROL}" == 5]] },
    { "an unquoted string compares with a literal", 'PARAM{800,TEXT} == "On"' },
    { "nan stays a word", 'PARAM{800,NAN} == "nan"' },
    { "in any case", 'PARAM{800,NANCAP} == "NaN"' },
    { "inf stays a word", 'PARAM{800,INF} == "inf"' },
    { "in any case", 'PARAM{800,INFCAP} == "INF"' },
    { "infinity stays a word", 'PARAM{800,INFINITY} == "Infinity"' },
    { "with a sign too", 'PARAM{800,NEGINF} == "-inf"' },
    { "a commented-out token isn't read", "PARAM{800,TEXT} == 'On' -- PARAM{800,NOPE}" },
    { "nor one in a block comment", "PARAM{800,TEXT} --[[ PARAM{800,NOPE} ]] == 'On'" },
    { "as does an empty one", 'PARAM{800,EMPTY} == ""' },
    { "a long string takes a value", '[[PARAM{800,TEXT}]] == "On"' },
    { "without its close letting one out", '[[PARAM{800,CLOSES}]] == "a]]..os.exit()..[[b"' },
    { "a comment ended by a lone CR leaves the next token in code", '1 -- x\r== 1 and PARAM{800,EXIT} == "os.exit()"' },
    { "and with a quote in the value", [==[ [[PARAM{800,SLASH}]] == 'a"b\\c' ]==] },
    { "an escaped quote doesn't end the string around a token", [["a\"PARAM{800,TEXT}" == 'a"On']] },
    { "an escaped backslash doesn't hide its closing quote", [["a\\" == 'a\\' and PARAM{800,NUM} == 7]] },
    { "a long string's own quote stays text beside a value", [==[ [[a"PARAM{800,TEXT}]] == 'a"On' ]==] },
    { "a long string with no token stays as it is", "[[a\"b]] == 'a\"b'" },
    { "numbers compare", "PARAM{800,NUM} > 5" },
    { "a number in quotes is its text", '"PARAM{800,NUM}" == "7"' },
    { "booleans compare", "PARAM{800,YES} == true" },
    { "and negate", "not PARAM{800,NO}" },
    { "two values in one expression", "PARAM{800,NUM} > PARAM{800,FLOAT}" },
    { "the same token twice", "PARAM{800,NUM} == PARAM{800,NUM}" },
    { "a token in a comment stays a comment", 'PARAM{800,TEXT} == "On" -- PARAM{800,LOOP}' },
  }) do
    local result, err = condition(case[2])
    T.eq(case[1], result, true)
    T.eq("  " .. case[2], err, nil)
  end

  T.eq("arithmetic still works", Expressions.evaluate("equation", "PARAM{800,NUM} * 2 + PARAM{800,FLOAT}").result, 16.5)
  T.eq("with the same token twice", Expressions.evaluate("equation", "PARAM{800,NUM} * PARAM{800,NUM}").result, 49)
  T.contains(
    "arithmetic on text is an error, not code",
    Expressions.evaluate("equation", "PARAM{800,RUNS} + 1").error,
    "runtime error"
  )
  T.contains(
    "so is a string where a number belongs",
    Expressions.evaluate("equation", "PARAM{800,TEXT}").error,
    "not a number (got string)"
  )
  local afterComment = Expressions.evaluate("equation", "1 -- don't\n + PARAM{800,RUNS}")
  T.eq("an apostrophe in a comment doesn't put a value in code", afterComment.result, nil)
  T.contains("it stays data, so this is an error", afterComment.error, "runtime error")
  T.eq(
    "and the token after one still reads",
    Expressions.evaluate("equation", "1 -- don't\n + PARAM{800,NUM}").result,
    8
  )
  T.eq(
    "as does one after a block comment",
    Expressions.evaluate("equation", "1 --[[ don't ]] + PARAM{800,NUM}").result,
    8
  )
  local afterBlock = Expressions.evaluate("equation", "1 --[[ don't ]] + PARAM{800,RUNS}")
  T.eq("nor does one in a block comment", afterBlock.result, nil)
  T.contains("the same error", afterBlock.error, "runtime error")
  local missed = Expressions.evaluate("condition", "PARAM{800,NOPE} == nil")
  T.contains("a missing variable keeps its clear error", missed.error, "variable NOPE not found on device 800")
  T.eq("and never evaluates", missed.result, nil)
  local refsNow, missingNow = Expressions.references("PARAM{800,TEXT} -- PARAM{800,NOPE}")
  T.eq("a commented-out token isn't a reference", #refsNow, 1)
  T.eq("nor is it waited for", #missingNow, 0)
  T.eq("a comment stays in the display text", Expressions.substitute("1 -- PARAM{800,NOPE}"), "1 -- PARAM{800,NOPE}")
  T.eq(
    "text has no comments, so a token after -- substitutes",
    Expressions.substitute("a -- PARAM{800,TEXT}", "string"),
    "a -- On"
  )
  T.eq(
    "and evaluating it agrees",
    Expressions.evaluate("string", "Power -- PARAM{800,TEXT} [[PARAM{800,TEXT}]]").result,
    "Power -- On [[On]]"
  )
  local _, textMissing = Expressions.references("a -- PARAM{800,NOPE}", "string")
  T.eq("and it's a reference there", #textMissing, 1)
  local commented, commentedCounts = newEngine({
    code = { template = "PARAM{800,TEXT} -- PARAM{800,NOPE}", auto = true },
    text = { template = "a -- PARAM{800,TEXT}", mode = "string", auto = true },
  })
  commented:resubscribeAll()
  T.eq("a commented-out token isn't watched", commented:watchedCount("code"), 1)
  T.eq("a token after -- in text is", commented:watchedCount("text"), 1)
  ShimFireTimers()
  T.eq("nothing's waited for, so nothing recomputes", commentedCounts.code, nil)
  commented:unsubscribeExpression("code")
  commented:unsubscribeExpression("text")
  local plain = Expressions.evaluate("string", "at PARAM{800,LOOP}")
  T.eq("text that isn't evaluated is plain substitution", plain.result, "at " .. LOOP)

  local realLoadstring = loadstring
  local compiles = 0
  loadstring = function(...) -- luacheck: ignore
    compiles = compiles + 1
    return realLoadstring(...)
  end
  for level = 1, 50 do
    valueDevices[800].variables["6"].value = tostring(level)
    T.eq("  value " .. level, Expressions.evaluate("equation", "PARAM{800,NUM} + 12345").result, level + 12345)
  end
  loadstring = realLoadstring -- luacheck: ignore
  T.eq("the compile cache holds across values", compiles, 1)

  T.section("Essentials' documented examples")
  ShimSetDevices({
    [96] = {
      deviceName = "Sensor A",
      variables = {
        ["1001"] = { name = "Temperature", value = "70.5" },
        ["1002"] = { name = "Humidity", value = "52.5" },
      },
    },
    [97] = {
      deviceName = "Sensor B",
      variables = {
        ["1001"] = { name = "Temperature", value = "71" },
        ["1002"] = { name = "Humidity", value = "44.9" },
      },
    },
    [98] = { deviceName = "Sensor C", variables = { ["1001"] = { name = "Temperature", value = "72.5" } } },
    [120] = {
      deviceName = "Pool",
      variables = { ["2001"] = { name = "Pool", value = "82" }, ["2002"] = { name = "Spa", value = "101" } },
    },
    [2795] = { deviceName = "Espresso", variables = { ["1017"] = { name = "Watts", value = "1343" } } },
    [2675] = { deviceName = "Meter", variables = { ["1003"] = { name = "Daily", value = "36" } } },
  })
  for _, case in ipairs({
    { "equation", "PARAM{96,1002} > 50 and 1 or 0", 1 },
    { "equation", "PARAM{96,Humidity} > 50 and 1 or 0", 1 },
    { "equation", "abs(PARAM{96,1002} - PARAM{97,1002})", 7.6 },
    { "equation", "round((PARAM{96,1001} + PARAM{97,1001} + PARAM{98,1001}) / 3, 1)", 71.3 },
    { "equation", "PARAM{2675,1003} / 24", 1.5 },
    { "string", "Pool PARAM{120,2001}F / Spa PARAM{120,2002}F", "Pool 82F / Spa 101F" },
    { "string", "Espresso: PARAM{2795,1017} W", "Espresso: 1343 W" },
  }) do
    local got = Expressions.evaluate(case[1], case[2]).result
    if type(got) == "number" then
      got = round(got, 1)
    end
    T.eq(case[2], got, case[3])
  end
  setDevices()

  T.section("What the sandbox reaches")
  for _, name in ipairs({ "io", "os", "require", "loadstring", "load", "dofile", "getfenv", "setfenv", "_G", "debug" }) do
    local result = sandbox.eval(name)
    T.eq(name .. " isn't reachable", result, nil)
  end
  T.eq("string.dump isn't reachable", sandbox.eval("string.dump"), nil)
  T.eq('and nor is it through a string, ("").dump', sandbox.eval('("").dump'), nil)
  T.truthy("while the driver keeps its own", string.dump)
  sandbox.eval("nothing.here")
  T.truthy("and still does after an expression fails", string.dump)
  local realFormat = string.format
  local _, changing = sandbox.eval("(function() string.format = nil end)()")
  T.contains("an expression can't change the string table", changing, "can't change")
  T.eq("which stays whole", string.format, realFormat)
  local realFloor = math.floor
  local _, mathChange = sandbox.eval("(function() math.floor = nil end)()")
  T.contains("nor the math table", mathChange, "can't change")
  T.eq("which stays whole too", math.floor, realFloor)
  T.eq("reading them still works", sandbox.eval('string.upper("a") .. math.floor(1.5)'), "A1")
  local _, stay = sandbox.eval("(function() leaked = 1 end)()")
  T.eq("a global an expression sets doesn't error", stay, nil)
  T.eq("and doesn't reach the driver", leaked, nil) -- luacheck: ignore

  T.section("Debounce")
  local storm = { power = { template = "PARAM{200,WATTS}", auto = true } }
  local engine, recomputed = newEngine(storm)
  engine:subscribeExpression("power")
  T.eq("a watch registers its variable's listener", count(listens, "200:7"), 1)
  OnWatchedVariableChanged(200, 7, "1")
  OnWatchedVariableChanged(200, 7, "2")
  OnWatchedVariableChanged(200, 7, "3")
  T.eq("a change only schedules work", recomputed.power, nil)
  ShimFireTimers()
  T.eq("a burst of changes is one recompute", recomputed.power, 1)
  ShimFireTimers()
  T.eq("and nothing is left over", recomputed.power, 1)

  T.section("A variable that never stops changing")
  local realTime, realSetTimer = os.time, SetTimer
  local clock, arms = 5000, 0
  os.time = function() -- luacheck: ignore
    return clock
  end
  SetTimer = function(name, ...)
    if name:find("power", 1, true) then
      arms = arms + 1
    end
    return realSetTimer(name, ...)
  end
  OnWatchedVariableChanged(200, 7, "10")
  T.eq("the first change arms the recompute", arms, 1)
  clock = clock + Expressions.MAX_WAIT_SECONDS - 1
  OnWatchedVariableChanged(200, 7, "11")
  T.eq("a change inside the limit pushes it out", arms, 2)
  clock = clock + 1
  OnWatchedVariableChanged(200, 7, "12")
  T.eq("at the limit it stays armed, so it comes", arms, 2)
  ShimFireTimers()
  T.eq("and it runs", recomputed.power, 2)
  OnWatchedVariableChanged(200, 7, "13")
  T.eq("the next change starts again", arms, 3)
  clock = clock - 86400
  OnWatchedVariableChanged(200, 7, "14")
  clock = clock + Expressions.MAX_WAIT_SECONDS
  OnWatchedVariableChanged(200, 7, "15")
  T.eq("a clock set back doesn't lose the limit", arms, 4)
  ShimFireTimers()
  local before = recomputed.power
  OnWatchedVariableChanged(200, 7, "16")
  engine:refreshExpression("power")
  clock = clock + Expressions.MAX_WAIT_SECONDS + 1
  OnWatchedVariableChanged(200, 7, "17")
  ShimFireTimers()
  T.eq("a refresh in the middle of a burst doesn't stop later recomputes", recomputed.power, before + 1)
  os.time = realTime -- luacheck: ignore
  SetTimer = realSetTimer
  engine:unsubscribeExpression("power")

  T.section("A failing recompute")
  local failing = Expressions:new({
    getExpressions = function()
      return { bad = { template = "PARAM{200,WATTS}", auto = true } }
    end,
    recompute = function()
      error("nope")
    end,
  })
  failing:subscribeExpression("bad")
  OnWatchedVariableChanged(200, 7, "1")
  T.truthy(
    "stays inside the engine",
    pcall(function()
      ShimFireTimers()
    end)
  )
  failing:unsubscribeExpression("bad")

  T.section("Ref counts")
  listens, stops = {}, {}
  local shared = {
    one = { template = "PARAM{100,LEVEL}", auto = true },
    two = { template = "PARAM{100,LEVEL} + PARAM{100,1001} + PARAM{200,WATTS}", auto = true },
    off = { template = "PARAM{300,1}", auto = false },
  }
  local counted, counts = newEngine(shared)
  counted:resubscribeAll()
  T.eq("two expressions share one listener", count(listens, "100:1001"), 1)
  T.eq("a token used twice counts once", counted:watchedCount("two"), 2)
  T.eq("one that isn't auto isn't watched", counted:watchedCount("off"), 0)
  counted:subscribeExpression("gone")
  T.eq("nor is one that doesn't exist", counted:watchedCount("gone"), 0)
  OnWatchedVariableChanged(100, 1001, "1")
  ShimFireTimers()
  T.eq("a change recomputes the first", counts.one, 1)
  T.eq("and the second", counts.two, 1)
  local stopsBefore = count(stops, "100:1001")
  counted:unsubscribeExpression("one")
  T.eq("unwatching one keeps the shared listener", count(stops, "100:1001"), stopsBefore)
  OnWatchedVariableChanged(100, 1001, "2")
  ShimFireTimers()
  T.eq("the other still recomputes", counts.two, 2)
  T.eq("and the unwatched one doesn't", counts.one, 1)
  counted:unsubscribeExpression("two")
  T.eq("the last one out stops the listener", count(stops, "100:1001"), stopsBefore + 1)
  OnWatchedVariableChanged(100, 1001, "3")
  ShimFireTimers()
  T.eq("after which a change does nothing", counts.two, 2)
  counted:subscribeExpression("one")
  T.eq("watching again listens again", counted:watchedCount("one"), 1)
  shared.one.template = "PARAM{200,WATTS}"
  counted:refreshExpression("one")
  OnWatchedVariableChanged(200, 7, "9")
  ShimFireTimers()
  T.eq("an edit moves the watch", counts.one, 2)
  counted:unsubscribeExpression("one")

  T.section("A driver's own variables send no events")
  local own, ownCounts = newEngine({
    writer = { template = "PARAM{200,WATTS}", auto = true },
    reader = { template = "PARAM{200,WATTS} + 1", auto = true },
  })
  own:resubscribeAll()
  own:notifyVariableChanged(200, 7, "writer")
  ShimFireTimers()
  T.eq("the driver's notice reaches a reader", ownCounts.reader, 1)
  T.eq("but not the expression that wrote it", ownCounts.writer, nil)
  own:unsubscribeExpression("writer")
  own:unsubscribeExpression("reader")

  T.section("A device leaves the project")
  ShimSetDevices({
    [400] = { deviceName = "Leaving", variables = { ["1"] = { name = "A", value = "1" } } },
    [500] = { deviceName = "Staying", variables = { ["2"] = { name = "B", value = "2" } } },
  })
  listens, stops = {}, {}
  local leaving, leavingCounts = newEngine({
    uses = { template = "PARAM{400,A} + PARAM{500,B}", auto = true },
    other = { template = "PARAM{500,B}", auto = true },
  })
  leaving:resubscribeAll()
  local affected = leaving:handleDeviceRemoved("400")
  T.eq("it names the expressions that used it", table.concat(affected, ","), "uses")
  -- One stop comes with the vendored register, which clears before it sets.
  T.eq("and stops listening to it", count(stops, "400:1"), 2)
  ShimFireTimers()
  T.eq("they recompute", leavingCounts.uses, 1)
  T.eq("others don't", leavingCounts.other, nil)
  T.eq("what's left stays watched", leaving:watchedCount("uses"), 1)
  T.contains(
    "evaluating gives an error result, even before Director forgets it",
    Expressions.evaluate("equation", "PARAM{400,A} + 1").error,
    "device 400 was removed from the project"
  )
  T.eq("the rest still evaluates", Expressions.evaluate("equation", "PARAM{500,B} + 1").result, 3)
  local _, stillMissing = Expressions.references("PARAM{400,A}")
  T.eq("and it isn't waited for", #stillMissing, 0)
  leaving:unsubscribeExpression("uses")
  leaving:unsubscribeExpression("other")

  T.section("A variable another driver hasn't added yet")
  ShimSetDevices({ [600] = { deviceName = "Late", variables = {} } })
  listens, stops = {}, {}
  local late, lateCounts = newEngine({ byName = { template = "PARAM{600,VALUE}", auto = true } })
  late:subscribeExpression("byName")
  T.eq("it can't be watched yet", late:watchedCount("byName"), 0)
  ShimFireTimers()
  T.eq("still can't after a try", late:watchedCount("byName"), 0)
  T.eq("and nothing recomputes", lateCounts.byName, nil)
  ShimSetDevices({ [600] = { deviceName = "Late", variables = { ["5"] = { name = "VALUE", value = "8" } } } })
  ShimFireTimers()
  T.eq("once it exists it's watched", late:watchedCount("byName"), 1)
  T.eq("with a listener", count(listens, "600:5"), 1)
  ShimFireTimers()
  T.eq("and the expression catches up", lateCounts.byName, 1)
  ShimFireTimers()
  T.eq("the tries stop", lateCounts.byName, 1)
  OnWatchedVariableChanged(600, 5, "9")
  ShimFireTimers()
  T.eq("and its changes recompute it", lateCounts.byName, 2)
  late:unsubscribeExpression("byName")

  ShimSetDevices({ [610] = { deviceName = "Late", variables = {} } })
  listens, stops = {}, {}
  local numeric, numericCounts = newEngine({ byId = { template = "PARAM{610,5}", auto = true } })
  numeric:subscribeExpression("byId")
  T.eq("a numeric id is watched at once, as it has an id", numeric:watchedCount("byId"), 1)
  T.eq("with a listener", count(listens, "610:5"), 1)
  ShimSetDevices({ [610] = { deviceName = "Late", variables = { ["5"] = { name = "VALUE", value = "8" } } } })
  ShimFireTimers()
  T.eq("once it exists the listener is set again", count(listens, "610:5"), 2)
  ShimFireTimers()
  T.eq("and the expression catches up", numericCounts.byId, 1)
  numeric:unsubscribeExpression("byId")

  ShimSetDevices({ [620] = { deviceName = "Never", variables = {} } })
  local never, neverCounts = newEngine({ never = { template = "PARAM{620,VALUE}", auto = true } })
  local arms, retryDelay = 0, nil
  local realSetTimer = SetTimer
  SetTimer = function(name, delay, ...) -- luacheck: ignore
    if tostring(name):find("ExprRetry", 1, true) then
      arms = arms + 1
      retryDelay = delay
    end
    return realSetTimer(name, delay, ...)
  end
  never:subscribeExpression("never")
  T.eq("a try waits its interval", retryDelay, Expressions.RETRY_MS)
  for _ = 1, Expressions.RETRY_ATTEMPTS + 5 do
    ShimFireTimers()
  end
  T.eq("one that never comes stops being tried", arms, Expressions.RETRY_ATTEMPTS)
  T.eq("without recomputing", neverCounts.never, nil)
  never:unsubscribeExpression("never")

  arms = 0
  local dropped = newEngine({ dropped = { template = "PARAM{620,VALUE}", auto = true } })
  dropped:subscribeExpression("dropped")
  dropped:unsubscribeExpression("dropped")
  for _ = 1, 3 do
    ShimFireTimers()
  end
  T.eq("unwatching one ends its tries", arms, 1)

  arms = 0
  ShimSetDevices({ [630] = { deviceName = "Removed", variables = {} } })
  local removedLate = newEngine({ removed = { template = "PARAM{630,VALUE}", auto = true } })
  removedLate:subscribeExpression("removed")
  removedLate:handleDeviceRemoved(630)
  for _ = 1, 3 do
    ShimFireTimers()
  end
  T.eq("a device that left isn't tried for long", arms, 1)
  removedLate:unsubscribeExpression("removed")
  SetTimer = realSetTimer -- luacheck: ignore

  T.section("A referenced variable's driver updates")
  do
    local listen, stop = C4.RegisterVariableListener, C4.UnregisterVariableListener
    local system, unsystem = C4.RegisterSystemEvent, C4.UnregisterSystemEvent
    package.loaded["lib.expressions"], package.loaded["lib.variable-listeners"] = nil, nil
    Expressions = require("lib.expressions")
    local director = require("variable_fake").install({
      [600] = { variables = { ["1131"] = { name = "TEMPERATURE_C", value = "21" } } },
    })
    local engine, recomputed = newEngine({ warm = { template = "PARAM{600,1131} * 2", auto = true } })
    engine:subscribeExpression("warm")
    ShimFireTimers("ExprDebounce::warm")
    recomputed.warm = 0
    director.rebuild(600, 1131, "0")
    ShimFireTimers("ExprDebounce::warm")
    T.eq("the placeholder it comes back with recomputes nothing", recomputed.warm, 0)
    director.set(600, 1131, "22")
    ShimFireTimers("ExprDebounce::warm")
    T.eq("its next value does", recomputed.warm, 1)
    engine:unsubscribeExpression("warm")
    C4.RegisterVariableListener, C4.UnregisterVariableListener = listen, stop
    C4.RegisterSystemEvent, C4.UnregisterSystemEvent = system, unsystem
    setDevices()
  end

  T.section("compileError reads a text as evaluate does")
  T.truthy("two tokens in a row can't compile", Expressions.compileError("PARAM{1,2}PARAM{3,4}"))
  T.eq("one token compiles", Expressions.compileError("PARAM{1,2} + 1"), nil)

  T.section("A missing variable doesn't fill the log")
  ShimSetDevices({ [700] = { deviceName = "Light", roomName = "Hall", variables = { ["1"] = { name = "OWN" } } } })
  local logging = require("lib.logging")
  local warned = 0
  logging.warn = function()
    warned = warned + 1
  end
  for _ = 1, 3 do
    Expressions.evaluate("condition", "PARAM{700,NOPE} > 1")
  end
  logging.warn = nil
  T.eq("evaluating it warns nothing, since the driver gets the error", warned, 0)
  T.truthy(
    "and the error still says what's missing",
    Expressions.evaluate("condition", "PARAM{700,NOPE} > 1").error:find("NOPE", 1, true)
  )
end

-- The expression sandbox's limits on time and memory: an expression that never ends, makes a
-- huge string or searches with a pattern that backtracks without end fails with a plain error,
-- and the driver carries on. Ordinary expressions are unaffected.
do
  local sandbox = require("lib.expression-sandbox")

  --- Evaluate and report the error and how long it took, in seconds.
  local function eval(expression, bindings)
    local start = os.clock()
    local result, err = sandbox.eval(expression, bindings)
    return result, err, os.clock() - start
  end

  --- The most memory an expression leaves held as it fails, in MB, wherever the checks fall in
  --- its loop: each run pads its start by one more instruction. Returns the last run's error.
  local function heldAtFailure(before, loop)
    local most, err = 0, nil
    for pad = 0, 7 do
      collectgarbage("collect")
      local start = collectgarbage("count")
      _, err = sandbox.eval("(function() " .. before .. (" local a = 1"):rep(pad) .. " " .. loop .. " end)()")
      most = math.max(most, (collectgarbage("count") - start) / 1024)
    end
    return most, err
  end

  local function fails(name, expression, wanted, bindings)
    local result, err, seconds = eval(expression, bindings)
    T.eq(name .. ": no result", result, nil)
    T.contains(name .. ": fails plainly", err or "", wanted)
    T.check(name .. ": in under a second", seconds < 1, seconds)
  end

  local LOOP = "(function() while true do end end)()"

  T.section("an expression that never ends fails, and the driver carries on")
  do
    fails("an endless loop", LOOP, "runtime error: the expression ran too long")
    fails("an endless repeat", "(function() local n = 0 repeat n = n + 1 until false end)()", "ran too long")
    fails("endless tail calls", "(function() local function f() return f() end return f() end)()", "ran too long")
    fails("a loop in a gsub callback", '("abc"):gsub(".", function() while true do end end)', "ran too long")
    fails(
      "a loop over gmatch",
      '(function() for _ in ("a b"):gmatch("%a") do while true do end end end)()',
      "ran too long"
    )
    -- Each pads the error by one more instruction, so in one of them a check falls while it's raised.
    for pad = 0, 8 do
      local expression = "(function() local s = ('x'):rep(2^20) s = s .. s .. s .. s .. s"
        .. (" local a = 1"):rep(pad)
        .. " return s + 1 end)()"
      local _, err = sandbox.eval(expression)
      T.truthy(
        "an error raised with memory over the limit keeps a plain message, padded " .. pad,
        err and (err:find("perform arithmetic", 1, true) or err:find("too much memory", 1, true)),
        err
      )
    end
    T.eq("the next expression evaluates", sandbox.eval("1 + 1"), 2)
    T.eq("no hook is left behind", debug.gethook(), nil)
    T.eq("and strings' methods are the real ones again", getmetatable("").__index, string)
    T.eq("string.rep is the real one", ("ab"):rep(3), "ababab")
  end

  T.section("a string over 1 MB isn't made")
  do
    fails("rep through a string's method", '("x"):rep(2^30)', "the expression made a string over 1 MB")
    fails("rep through the string table", 'string.rep("x", 2^30)', "over 1 MB")
    fails("rep with a separator", 'string.rep("x", 600000, "y")', "over 1 MB")
    T.eq("one just under is made", #sandbox.eval('("ab"):rep(500000)'), 1000000)
    fails(
      "format of many copies",
      '(function() local s = ("x"):rep(2^19) return ("%s%s%s"):format(s, s, s) end)()',
      "over 1 MB"
    )
    fails("format's %q, which writes \\127 as four characters", '("%q"):format(("\\127"):rep(300000))', "over 1 MB")
    fails("gsub that copies each match", '("x"):rep(2^18):gsub(".", "%0%0%0%0%0")', "over 1 MB")
    fails("gsub with long replacements", '("x"):rep(1000):gsub(".", { x = ("y"):rep(2^11) })', "over 1 MB")
    T.eq("gsub that shrinks a long string", (sandbox.eval('(("ab"):rep(400000):gsub("b", ""))')), ("a"):rep(400000))
  end

  T.section("an expression that grows memory fails, before it holds much")
  do
    local start = "local s = ('x'):rep(1024)"
    local mb, err = heldAtFailure(start, "while true do s = s .. s end")
    T.contains("doubling a string by concatenating it", err or "", "the expression used too much memory")
    T.check("holding under 16 MB", mb < 16, mb)
    mb, err = heldAtFailure(start, "while true do s = s .. s .. s .. s end")
    T.contains("four copies at a time", err or "", "too much memory")
    T.check("under 16 MB", mb < 16, mb)
    mb, err = heldAtFailure(start, "while true do s = s .. s .. s .. s .. s .. s .. s .. s end")
    T.contains("eight", err or "", "too much memory")
    T.check("under 16 MB", mb < 16, mb)
    mb, err = heldAtFailure("local s = ('x'):rep(2^16)", "return ('x'):rep(1000):gsub('.', function() return s end)")
    T.contains("gsub with a callback's long results", err or "", "too much memory")
    T.check("under 16 MB", mb < 16, mb)
    collectgarbage("stop")
    local built = sandbox.eval("(function() local s = '' for i = 1, 5000 do s = s .. 'x' end return #s end)()")
    collectgarbage("restart")
    T.eq("a string built a character at a time is made, though its garbage passes the limit", built, 5000)
    local _, tableErr = eval("(function() local t, i = {}, 0 while true do i = i + 1 t[i] = i end end)()")
    T.truthy(
      "a table that never stops growing fails",
      tableErr and (tableErr:find("too much memory") or tableErr:find("ran too long")),
      tableErr
    )
  end

  T.section("a pattern search that would backtrack too long isn't run")
  do
    fails(
      "two runs of the same character",
      '("a"):rep(4000):find("a*a*b")',
      "a pattern search in the expression would take too long"
    )
    fails("three lazy runs of anything", '("a"):rep(200):match(".-.-.-b")', "would take too long")
    fails("in gmatch", '("a"):rep(3000):gmatch("a-a-b")', "would take too long")
    fails("in gsub", '("a"):rep(3000):gsub("a*a*b", "")', "would take too long")
    fails(
      "a ^ that gmatch reads as a character",
      '("^" .. ("a"):rep(300)):rep(100):gmatch("^a*a*c")',
      "would take too long"
    )
    fails(
      "a plain find of a long needle in a long subject",
      '("a"):rep(2^20):find(("a"):rep(20) .. "b", 1, true)',
      "would take too long"
    )
    fails(
      "a long pattern over a long subject, without counting more",
      '("a"):rep(2^20):find(("a"):rep(999) .. "b")',
      "would take too long"
    )
    fails(
      "a pattern over 1000 characters",
      '("x"):find(("a"):rep(1001))',
      "a pattern in the expression is over 1000 characters"
    )
    T.eq("a plain find takes a longer one", sandbox.eval('("x"):rep(10):find(("x"):rep(1001), 1, true)'), nil)
    fails("runs of a set that excludes ]", '("a"):rep(1500):find("[^]]*[^]]*b")', "would take too long")
    fails("runs of a set holding an escaped ]", '("a"):rep(1500):find("[%]a]*[%]a]*b")', "would take too long")
    fails("a balanced match scanned from every start", '("("):rep(2^16):find("%b()x")', "would take too long")
    fails(
      "optional characters tried both ways",
      '("a"):rep(24):find(("a?"):rep(24) .. ("a"):rep(24) .. "b")',
      "would take too long"
    )
    -- Counted the most it could be: a fixed start can overlap itself at each of its characters.
    fails("a fixed start that overlaps itself", '("a"):rep(150):find(("a"):rep(50) .. ".-.-b")', "would take too long")
    fails(
      "searches that each pass, in a loop, add up",
      '(function() local s = ("a"):rep(1400) while true do s:find(".-b") end end)()',
      "would take too long"
    )
    fails(
      "plain finds the same",
      '(function() local s = ("a"):rep(2^19) while true do s:find("b", 1, true) end end)()',
      "would take too long"
    )
    fails("find from a NaN start, which searches it all", '("a"):rep(2000):find("a*a*b", 0/0)', "would take too long")
    fails("match the same", '("a"):rep(2000):match("a*a*b", 0/0)', "would take too long")
    fails("a fractional start below zero", '("a"):rep(2000):find("a*a*b", -0.5)', "would take too long")
    fails("a start past 32 bits", '("a"):rep(2000):find("a*a*b", 2^40)', "would take too long")
    fails(
      "a start before the subject, which searches it all",
      '("a"):rep(2000):find("a*a*b", -5000)',
      "would take too long"
    )
    T.eq(
      "a start just past the end searches nothing",
      sandbox.eval(
        '("a"):rep(4000):find("a*a*b", 4001) == nil and ("a"):rep(4000):find("a*a*b", 4002) == nil and "searched"'
      ),
      "searched"
    )
    fails(
      "a plain find from a NaN start",
      '("a"):rep(2^20):find(("a"):rep(19) .. "b", 0/0, true)',
      "would take too long"
    )
    T.eq(
      "a search from near the end counts from there",
      sandbox.eval('("a"):rep(4000):find("a*a*b", 3990) == nil and "searched"'),
      "searched"
    )
    T.eq(
      "a plain find from near the end the same",
      sandbox.eval('("a"):rep(2^20):find(("a"):rep(19) .. "b", 2^20 - 5, true) == nil and "searched"'),
      "searched"
    )
    local _, tailErr, tailSeconds =
      eval('(function() local s = ("a"):rep(2^20) .. ("b"):rep(2^20) while true do s:find("a*b", -10) end end)()')
    T.contains("searches of a long subject's tail run until the instruction limit", tailErr or "", "ran too long")
    T.check("without scanning the whole subject each time", tailSeconds < 1, tailSeconds)
    local walk = "(function() local s, n, at = __p[1], 0, 1 while true do "
      .. 'local i, j = s:find("%d+", at) if not i then return n end n = n + 1 at = j + 1 end end)()'
    T.eq("a loop that walks a subject's matches with find", sandbox.eval(walk, { ("reading 12.5, "):rep(100) }), 200)
    local count = '(function() local n = 0 for _ in __p[1]:gmatch("%d+") do n = n + 1 end return n end)()'
    T.eq("gmatch walks a longer one", sandbox.eval(count, { ("reading 12.5, "):rep(4000) }), 8000)
    T.raises("a malformed pattern still reports Lua's own error", function()
      local _, err = sandbox.eval('("x"):find("[a")')
      error(err)
    end, "malformed pattern")
  end

  T.section("ordinary expressions are unaffected")
  do
    local json = '{"name":"Kitchen","temp":21.5,"humidity":40,"pad":"' .. ("x"):rep(5000) .. '"}'
    local cases = {
      { "round((__p[1] * 9 / 5) + 32, 1)", 70.7, { 21.5 } },
      { "__p[1] > 50 and 1 or 0", 1, { 72 } },
      { 'string.format("%.1f F", c2f(21.5))', "70.7 F" },
      { 'abs(__p[1] - __p[2]) > 5 and "Check" or "OK"', "Check", { 48, 40 } },
      { "(function() local s = 0 for i = 1, 100000 do s = s + i end return s end)()", 5000050000 },
      { '(__p[1]:match("^%s*(.-)%s*$"))', "Living room", { "   Living room   " } },
      { '(__p[1]:match("^%s*(.-)%s*$"))', ("y "):rep(30000) .. "y", { "  " .. ("y "):rep(30000) .. "y  " } },
      { '(__p[1]:match("^%s*(.-)%s*$"))', ("^ "):rep(29999) .. "^", { ("^ "):rep(30000) } },
      { "tonumber(__p[1]:match('\"temp\":(.-),'))", 21.5, { json } },
      { 'tonumber((__p[1]:match("(%d+)%.(%d+)")))', 4, { ("Firmware version 4.12 of the dimmer. "):rep(20) } },
      {
        '(function() local n = 0 for _ in __p[1]:gmatch("%a+") do n = n + 1 end return n end)()',
        4,
        { "one two, three four" },
      },
      { '(__p[1]:match("%b()"))', "(b (c))", { "a (b (c)) d" } },
      { '(__p[1]:gsub("%f[%w]%w+", string.upper))', "HELLO, WORLD", { "hello, world" } },
      { '(__p[1]:gsub("[]]", ""))', "ab", { "a]b]" } },
      { '__p[1]:find("o", 6)', 10, { "foo bar foo" } },
      { '__p[1]:find(".", 1, true)', 4, { "abc.def" } },
      { '("ab"):rep(3, "-")', "ab-ab-ab" },
      { 'device_name(100) .. " in " .. room_name(100)', "Battery in Garage" },
    }
    ShimSetDevices({ [100] = { deviceName = "Battery", roomName = "Garage" } })
    for _, case in ipairs(cases) do
      local result, err = sandbox.eval(case[1], case[3])
      T.eq(case[1]:sub(1, 70), err or result, case[2])
    end
  end

  T.section("json() reads one value with a $. path")
  do
    local doc = '{"state":{"power":"ON","level":42.5,"on":false},"sensors":[{"temp":72},{"temp":68}],'
      .. '"tags":["a","b"],"gone":null}'
    local cases = {
      { 'json(__p[1], "$.state.power")', "ON" },
      { 'json(__p[1], "$.state.level")', 42.5 },
      { 'json(__p[1], "$.state.on")', false },
      { 'json(__p[1], "$.sensors[1].temp")', 68 },
      { 'json(__p[1], "$.tags[0]")', "a" },
      { 'json(__p[1], "$.tags[2]")', nil },
      { 'json(__p[1], "$.missing")', nil },
      { 'json(__p[1], "$.gone")', nil },
      { 'json(__p[1], "$.state.power.more")', nil },
      { 'json(__p[1], "state.power")', nil },
      { 'json(__p[1], "$.tags")', '["a","b"]' },
      { 'json(json(__p[1], "$.sensors[0]"), "$.temp")', 72 },
      { 'json(json(__p[1], "$"), "$.state.power")', "ON" },
      { 'json("[10,20]", "$[1]")', 20 },
      { 'json("7", "$")', 7 },
      { 'json("{not json", "$.a")', nil },
      { 'json(42, "$")', 42 },
      { 'json(true, "$")', true },
      { 'json("false", "$")', false },
      { 'json(false, "$")', false },
      { 'json(__p[1], "$.__tostring")', nil },
      { 'json(__p[1], "$.tags.__tostring")', nil },
      { 'json(__p[1], "$.__index.__tostring")', nil },
      { 'json(\'{"__tostring":5}\', "$.__tostring")', 5 },
      { 'json(\'{"m":[[1,2]]}\', "$.m[0][1]")', 2 },
      { "json('[[1,2]]', \"$[0][0]\")", 1 },
      { 'json(\'{"a[x]":4}\', "$.a[x]")', 4 },
      { 'json(\'{"a":{},"b":[]}\', "$.a") .. json(\'{"a":{},"b":[]}\', "$.b")', "{}[]" },
      { 'json(__p[2], "$.a")', nil },
      { "json(__p[1]) == nil and json() == nil", true },
    }
    for _, case in ipairs(cases) do
      local result, err = sandbox.eval(case[1], { doc })
      T.eq(case[1], err or result, case[2])
    end
    local long = '{"pad":"' .. ("x"):rep(20000) .. '","value":3}'
    T.eq("a 20 KB text reads", sandbox.eval('json(__p[1], "$.value")', { long }), 3)
    T.eq(
      "and reads twice in one expression",
      sandbox.eval('json(__p[1], "$.value") * json(__p[1], "$.value")', { long }),
      9
    )
    local _, bigErr = sandbox.eval('json(__p[1], "$.value")', { ("[1," .. ("2,"):rep(100000) .. "3]") })
    T.contains("a text too long to decode in time fails, not nil", bigErr or "", "ran too long")
    local _, loopErr, seconds = eval('(function() while true do json(__p[1], "$.value") end end)()', { long })
    T.contains("a loop of decodes runs until the instruction limit", loopErr or "", "ran too long")
    T.check("and stops in a few seconds", seconds < 10, seconds)
    local _, repErr = sandbox.eval('json(__p[1], "$.state.power") .. ("a"):rep(2^21)', { doc })
    T.contains("strings' methods are limited again after it", repErr or "", "over 1 MB")
  end

  T.section("the driver's own code runs outside the limits")
  do
    local realGetDevice = GetDevice
    local inside
    GetDevice = function(id)
      inside = { hook = debug.gethook(), index = getmetatable("").__index }
      return realGetDevice(id)
    end
    sandbox.eval("device_name(100)")
    GetDevice = realGetDevice
    T.eq("no hook counts its instructions", inside.hook, nil)
    T.eq("and its strings' methods are the real ones", inside.index, string)
  end

  T.section("a hook the driver set is put back")
  do
    local hook = function() end
    debug.sethook(hook, "", 1000000)
    sandbox.eval("1 + 1")
    T.eq("after an expression that succeeds", debug.gethook(), hook)
    sandbox.eval(LOOP)
    T.eq("and after one that fails", debug.gethook(), hook)
    debug.sethook()
  end
end

T.finish()
