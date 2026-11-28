-- Plain Lua check of the effect send cap. Run from src/: lua test/test_send_limiter.lua
package.path = "./?.lua;" .. package.path
local limiter = require("send-limiter")

-- a burst up to the cap goes through, the next is refused
local l = limiter.new(4)
for i = 1, 4 do
  assert(l:take(100) == true, "burst send " .. i)
end
assert(l:take(100) == false, "fifth send in the same instant is refused")

-- tokens refill at the rate: a quarter second buys one send
assert(l:take(100.25) == true, "refilled after 0.25 s")
assert(l:take(100.25) == false, "only one token refilled")

-- a long idle never banks more than the burst
assert(l:take(200) == true, "after idle")
for i = 2, 4 do
  assert(l:take(200) == true, "burst after idle " .. i)
end
assert(l:take(200) == false, "idle does not exceed the burst")

-- 27 lights stepping every 4 s ask for 6.75 sends/s; the driver's 2/s cap lets about 2/s through
l = limiter.new(2)
local sent, t = 0, 0
for _ = 1, 27 * 15 do
  t = t + 4 / 27
  if l:take(t) then
    sent = sent + 1
  end
end
assert(sent >= 118 and sent <= 124, "about 2 sends/s over 60 s, got " .. sent)

print("test_send_limiter: ok")
