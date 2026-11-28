-- Token bucket shared by every light's color effect: caps Zigbee color sends per second across the driver.
-- Pure Lua so it can be tested off the hub; see effect_step_color in dimmer.lua for why (sc-31).
local limiter = {}
limiter.__index = limiter

function limiter.new(rate, burst)
  return setmetatable({ rate = rate, burst = burst or rate, tokens = burst or rate, last = nil }, limiter)
end

-- true if a send may go now; now is seconds (fractional is fine)
function limiter:take(now)
  if self.last then
    self.tokens = math.min(self.burst, self.tokens + math.max(0, now - self.last) * self.rate)
  end
  self.last = now
  if self.tokens >= 1 then
    self.tokens = self.tokens - 1
    return true
  end
  return false
end

return limiter
