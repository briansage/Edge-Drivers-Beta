-- Token bucket shared by every light's color effect: caps Zigbee color sends per second across the driver.
-- Pure Lua so it can be tested off the hub; see effect_step_color in dimmer.lua for why (sc-31).
-- Fair across lights: a light refused at its last step holds a token back from any light that has waited
-- less, while its next step is due within one refill (1 / rate). So lights stepping at the same instant (a
-- mirror group, a scene) take turns instead of the first callers winning every time, and a held token is
-- never kept long enough to be lost to the burst cap.
local limiter = {}
limiter.__index = limiter

local FORGET = 60 -- seconds without a step before a light is dropped from the table

function limiter.new(rate, burst)
  return setmetatable({ rate = rate, burst = burst or rate, tokens = burst or rate, last = nil, keys = {} }, limiter)
end

-- true if a send for key (a device id) may go now; now is seconds (fractional is fine). cost is the number of
-- Zigbee commands the step sends (default 1), capped at the burst so a step can always go from a full bucket.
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
  me.asked = now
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
      ahead = ahead + 1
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

return limiter
