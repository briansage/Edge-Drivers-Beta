-- Plain Lua check that Progressive On or Off ends a running color effect while circadian is Active (sc-46).
-- Loads the real dimmer.lua with the SmartThings libraries stubbed. Run from src/: lua test/test_prog_replaces_effect.lua
package.path = "./?.lua;" .. package.path

-- Any field is another stub; calling one returns {name, value}, which is what a capability event looks like here.
local function stub(name)
  return setmetatable({}, {
    __index = function(_, k)
      return stub(name .. "." .. k)
    end,
    __call = function(_, value)
      return { name = name, value = value }
    end,
  })
end
for _, m in ipairs({
  "st.capabilities",
  "st.zigbee.zcl.clusters",
  "st.utils",
  "cosock.socket",
  "utils-xy-lidl",
  "writeAttribute",
  "child-devices",
}) do
  package.preload[m] = function()
    return stub(m)
  end
end
-- the real limiter, recording which lights' keys are forgotten
local forgotten = {}
local real_limiter = require("send-limiter")
package.loaded["send-limiter"] = {
  new = function(...)
    local l = real_limiter.new(...)
    local forget = l.forget
    function l:forget(key)
      forgotten[key] = true
      return forget(self, key)
    end
    return l
  end,
}
local dimmer = require("dimmer")

local function new_device()
  local fields, events = {}, {}
  local device = {
    id = "light",
    preferences = {},
    thread = { cancel_timer = function() end, call_with_delay = function() end },
    events = events,
  }
  function device:get_field(k)
    return fields[k]
  end
  function device:set_field(k, v)
    fields[k] = v
  end
  function device:emit_event(e)
    events[#events + 1] = e
  end
  function device:get_latest_state()
    return "off" -- off, so turning circadian on starts no timer
  end
  function device:supports_capability_by_id()
    return true
  end
  return device
end

local function emitted(device, name, value)
  for _, e in ipairs(device.events) do
    if e.name:sub(-#name) == name and e.value == value then
      return true
    end
  end
  return false
end

local function effect_with_circadian()
  local device = new_device()
  dimmer.circadian_Light_handler(nil, device, { args = { value = "Active" } })
  device:set_field("colorChanging", "Active") -- a color effect is running
  device:set_field("colorChanging_timer", "running")
  return device
end

for _, handler in ipairs({ "prog_On_handler", "prog_Off_handler" }) do
  local device = effect_with_circadian()
  forgotten[device.id] = nil
  dimmer[handler](nil, device, { args = { value = "Active" } })
  assert(device:get_field("colorChanging") == "Inactive", handler .. ": the effect it replaced still shows Active")
  assert(emitted(device, "colorChanging.colorChanging", "Inactive"), handler .. ": no Color Changing Inactive event")
  assert(forgotten[device.id], handler .. ": the ended effect still holds its place in the send limiter")
  assert(device:get_field("circadian[device]") == "Inactive", handler .. ": circadian was not turned off")
  assert(emitted(device, "circadian.circadian", "Inactive"), handler .. ": no circadian Inactive event")
end
print("ok")
