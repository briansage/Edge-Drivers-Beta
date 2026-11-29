-- Plain Lua check of the effect send cap. Run from src/: lua test/test_send_limiter.lua
package.path = "./?.lua;" .. package.path
local limiter = require("send-limiter")

-- a burst up to the cap goes through, the next is refused
local l = limiter.new(4)
for i = 1, 4 do
  assert(l:take(100, "a") == true, "burst send " .. i)
end
assert(l:take(100, "a") == false, "fifth send in the same instant is refused")

-- tokens refill at the rate: a quarter second buys one send
assert(l:take(100.25, "a") == true, "refilled after 0.25 s")
assert(l:take(100.25, "a") == false, "only one token refilled")

-- a long idle never banks more than the burst
assert(l:take(200, "a") == true, "after idle")
for i = 2, 4 do
  assert(l:take(200, "a") == true, "burst after idle " .. i)
end
assert(l:take(200, "a") == false, "idle does not exceed the burst")

-- a backward clock step doesn't freeze sends
l = limiter.new(2)
assert(l:take(1000, "a") and l:take(1000, "a"), "burst")
assert(l:take(400, "a") == false, "no token after the clock moves back")
assert(l:take(400.5, "a") == true, "refills from the new clock at once")

-- a step that sends two commands (Progressive On level plus color temperature) takes two tokens
l = limiter.new(2)
assert(l:take(500, "a", 2) == true, "cost 2 from a full bucket")
assert(l:take(500, "b") == false, "nothing left after a cost-2 send")
assert(l:take(500.5, "b") == true, "one token after 0.5 s")
assert(l:take(500.5, "a", 2) == false, "cost 2 needs two tokens")

-- a cost above the burst still goes through from a full bucket, so it can't stall forever
l = limiter.new(2)
assert(l:take(600, "a", 3) == true, "cost above the burst is clamped to it")
assert(l:take(600, "a") == false, "and empties the bucket")

-- lights each step on a fixed period from a start offset, in key order when they step at the same instant
-- (as a mirror group does in one callback). Returns the total sends and the longest stretch any light went
-- without a send, counting from the start and up to the end.
local function run(starts, step, dur)
  l = limiter.new(2)
  local steps = {}
  for key, start in ipairs(starts) do
    for t = start, dur, step do
      steps[#steps + 1] = { t = t, key = key }
    end
  end
  table.sort(steps, function(a, b)
    if a.t ~= b.t then
      return a.t < b.t
    end
    return a.key < b.key
  end)
  local total, last, gap = 0, {}, 0
  for key in ipairs(starts) do
    last[key] = 0
  end
  for _, s in ipairs(steps) do
    if l:take(s.t, s.key) then
      total = total + 1
      gap = math.max(gap, s.t - last[s.key])
      last[s.key] = s.t
    end
  end
  for key in ipairs(starts) do
    gap = math.max(gap, dur - last[key])
  end
  return total, gap
end

-- 27 lights spread over a 4 s step ask for 6.75 sends/s; the driver's 2/s cap lets about 2/s through
local spread = {}
for i = 1, 27 do
  spread[i] = i * 4 / 27
end
local total = run(spread, 4, 60)
assert(total >= 110 and total <= 122, "about 2 sends/s over 60 s, got " .. total)

-- 3 lights stepping within 10 ms of each other every 4 s: each sends at least once every 12 s
local _, gap = run({ 0, 0.01, 0.02 }, 4, 60)
assert(gap <= 12, "3 lights 10 ms apart: longest wait " .. gap)

-- a mirror group of 6 stepping in one callback every 4 s: each member sends at least once every 16 s
_, gap = run({ 0, 0, 0, 0, 0, 0 }, 4, 60)
assert(gap <= 16, "group of 6: longest wait " .. gap)

-- 27 lights started within 1 s, stepping every 4 s for 300 s: each sends at least once every 60 s, and the
-- total stays within 2 sends/s plus the burst
local clustered = {}
for i = 1, 27 do
  clustered[i] = (i - 1) / 27
end
total, gap = run(clustered, 4, 300)
assert(gap <= 60, "27 lights within 1 s: longest wait " .. gap)
assert(total <= 2 * 300 + 2, "27 lights within 1 s: " .. total .. " sends in 300 s")

print("test_send_limiter: ok")
