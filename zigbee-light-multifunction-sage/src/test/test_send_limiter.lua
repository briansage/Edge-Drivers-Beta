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

-- n color lights spread over a 4 s step, plus one slow ramp light (Progressive On) stepping every ramp_step
-- seconds at ramp_cost from offset, for dur seconds. Returns how many ramp steps were sent.
local function ramp_sends(n, ramp_step, ramp_cost, offset, dur)
  l = limiter.new(2)
  local steps = {}
  for key = 1, n do
    for t = key * 4 / n, dur, 4 do
      steps[#steps + 1] = { t = t, key = key, cost = 1 }
    end
  end
  for t = offset, dur, ramp_step do
    steps[#steps + 1] = { t = t, key = "ramp", cost = ramp_cost }
  end
  table.sort(steps, function(a, b)
    return a.t < b.t
  end)
  local sent = 0
  for _, s in ipairs(steps) do
    if l:take(s.t, s.key, s.cost) and s.key == "ramp" then
      sent = sent + 1
    end
  end
  return sent
end

-- a ramp stepping every 90 s keeps its place in line among 27 color lights
for _, offset in ipairs({ 0.2, 0.4, 0.6, 0.8 }) do
  local sent = ramp_sends(27, 90, 1, offset, 1800)
  assert(sent >= 8, "90 s ramp among 27 color lights, offset " .. offset .. ": " .. sent .. " sent")
end

-- a cost-2 ramp step among 4 color lights is held for until a full bucket comes round
for _, offset in ipairs({ 0.2, 0.4, 0.6, 0.8 }) do
  local sent = ramp_sends(4, 90, 2, offset, 1800)
  assert(sent >= 5, "90 s cost-2 ramp among 4 color lights, offset " .. offset .. ": " .. sent .. " sent")
end

-- Party Time, End on 27 lights: each light's circadian handback asks as its End arrives, 0.1 s apart, and a
-- refused one retries each second (circadian_send_capped in dimmer.lua). Every light gets its send within 20 s
-- (sc-52), and the sends never pass the cap.
l = limiter.new(2)
local asks, sent_at, sends = {}, {}, {}
for i = 1, 27 do
  asks[#asks + 1] = { t = 0.1 * i, key = "light" .. i }
end
while #asks > 0 do
  table.sort(asks, function(a, b)
    return a.t < b.t
  end)
  local a = table.remove(asks, 1)
  assert(a.t <= 60, a.key .. " still refused at " .. a.t .. " s")
  if l:take(a.t, a.key) then
    sent_at[a.key] = a.t
    sends[#sends + 1] = a.t
  else
    asks[#asks + 1] = { t = a.t + 1, key = a.key }
  end
end
for i = 1, 27 do
  local t = sent_at["light" .. i]
  assert(t and t <= 20, "light" .. i .. " handed back at " .. tostring(t))
end
for i = 1, #sends do
  local n = 0
  for j = i, #sends do
    if sends[j] < sends[i] + 1 then
      n = n + 1
    end
  end
  assert(n <= 3, "at most the burst plus one refill in any second, got " .. n .. " from " .. sends[i])
end

-- A stopped effect's key holds a token back for a step that never comes, until it's forgotten (sc-52). "fx" is
-- refused at 704, so its next step is due at 708; "b" takes one of the two tokens there, leaving one.
local function ask_after_stop(forget)
  local lim = limiter.new(2)
  assert(lim:take(700, "fx") and lim:take(700, "b"), "first steps")
  assert(lim:take(704, "b") and lim:take(704, "b"), "b empties the bucket")
  assert(lim:take(704, "fx") == false, "fx refused, due again at 708")
  if forget then
    lim:forget("fx")
  end
  assert(lim:take(708, "b"), "b steps at 708")
  return lim:take(708, "handback")
end
assert(ask_after_stop(false) == false, "a refused effect key holds the last token")
assert(ask_after_stop(true) == true, "once forgotten, the handback gets that token")

print("test_send_limiter: ok")
