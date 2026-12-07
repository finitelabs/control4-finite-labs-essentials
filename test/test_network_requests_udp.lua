-- Network Requests' UDP sends release their binding once the datagram is out.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_network_requests_udp.lua

require("c4_shim")
local T = require("testlib")
local H = require("license_harness")

local function data(t)
  return { DATA = C4:Base64Encode(JSON:encode(t)) }
end

H.load("network_requests", H.LICENSED)
UIRequest(
  "_SAVE_REQUEST",
  data({
    name = "Doorbell",
    originalName = "Doorbell",
    type = "udp",
    host = "198.51.100.40",
    port = 9000,
    payload = "ring",
  })
)

T.section("A UDP send releases its binding after the datagram is out")
ShimResetSentFrames()
ExecuteCommand("Send Request", { Request = "Doorbell" })
local frames = ShimSentFrames()
T.eq("one datagram is sent", #frames, 1)
local binding = frames[1].binding
local addresses = ShimNetworkBindings()
T.eq("its binding points at the host while it sends", addresses[binding], "198.51.100.40")
ShimFireTimers()
T.eq("then the binding is left with no host", addresses[binding], "")

T.section("The next send reuses a released binding")
for _ = 1, 50 do
  ExecuteCommand("Send Request", { Request = "Doorbell" })
  ShimFireTimers()
end
local used = {}
for _, frame in ipairs(ShimSentFrames()) do
  used[frame.binding] = true
end
local count, held = 0, 0
for b in pairs(used) do
  count = count + 1
  if addresses[b] ~= "" then
    held = held + 1
  end
end
T.eq("51 sends use no more than 50 bindings", count, 50)
T.eq("and none is left holding a host", held, 0)

T.finish()
