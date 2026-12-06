-- Token bucket shared by every light's color effect: caps Zigbee color sends per second across the driver.
-- Pure Lua so it can be tested off the hub; see effect_step_color in dimmer.lua for why (sc-31).
-- Fair across lights: a light refused at its last step holds a token back from any light that has waited
-- less, while its next step is due within one refill (1 / rate). So lights stepping at the same instant (a
-- mirror group, a scene) take turns instead of the first callers winning every time, and a held token is
-- never kept long enough to be lost to the burst cap.
local limiter = {}
limiter.__index = limiter

-- Seconds without a step before a light is dropped from the table. Longer than any capped step: a Progressive On
-- step can be 2700 s apart, and a light forgotten between steps would lose its place in line every time.
local FORGET = 2760

function limiter.new(rate, burst)
  return setmetatable({ rate = rate, burst = burst or rate, tokens = burst or rate, last = nil, keys = {} }, limiter)
end

-- true if a send for key (a device id) may go now; now is seconds (fractional is fine). cost is the number of
-- Zigbee commands the step sends (default 1), capped at the burst so a step never needs more than a full bucket.
-- A waiting light holds back as many tokens as its own step costs.
function limiter:take(now, key, cost)
  cost = math.min(cost or 1, self.burst)
  if self.last then
    self.tokens = math.min(self.burst, self.tokens + math.max(0, now - self.last) * self.rate)
  end
  self.last = now
  local me = self.keys[key]
  if me then
    me.every = now - me.asked
  else
    me = { sent = now }
    self.keys[key] = me
  end
  me.asked, me.cost = now, cost
  local ahead = 0
  for k, other in pairs(self.keys) do
    if now - other.asked > FORGET then
      self.keys[k] = nil
    elseif
      k ~= key
      and other.refused
      and other.every
      and other.sent < me.sent
      and math.abs(other.asked + other.every - now) <= 1 / self.rate
    then
      ahead = ahead + other.cost
    end
  end
  if self.tokens >= cost + ahead then
    self.tokens = self.tokens - cost
    me.sent, me.refused = now, false
    return true
  end
  me.refused = true
  return false
end

-- Drops key once its effect stops. A refused key otherwise holds a token back, for up to one step period, for a
-- step that never comes (sc-52).
function limiter:forget(key)
  self.keys[key] = nil
end

return limiter
