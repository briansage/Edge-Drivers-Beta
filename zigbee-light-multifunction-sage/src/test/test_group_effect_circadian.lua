-- Plain Lua check of what the circadian control shows on mirror group lights during a group color effect (sc-47).
-- Loads the real dimmer.lua with the SmartThings libraries stubbed. Run from src/: lua test/test_group_effect_circadian.lua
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
  "utils-xy-lidl",
  "writeAttribute",
  "child-devices",
}) do
  package.preload[m] = function()
    return stub(m)
  end
end
package.preload["cosock.socket"] = function()
  return {
    gettime = function()
      return 0
    end,
  }
end
local dimmer = require("dimmer")

local all = {}
local driver = {
  get_devices = function()
    return all
  end,
}

local function new_device(id, mirror, child)
  local fields, events = { mirror_group_function = mirror, colorChanging_timer = "stopped" }, {} -- as do_init leaves it
  local device = {
    id = id,
    network_type = child and "DEVICE_EDGE_CHILD" or "DEVICE_ZIGBEE",
    preferences = { onOffGroup = 1, colorTransTime = 1, onLevelEnd = 100, onTransTime = 0 },
    driver = driver,
    thread = {
      cancel_timer = function() end,
      call_with_delay = function() end,
      call_on_schedule = function()
        return {}
      end,
    },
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
  function device:emit_event_for_endpoint() end
  function device:get_child_by_parent_assigned_key() end
  function device:get_latest_state()
    return "off"
  end -- off, so turning circadian on starts no timer
  function device:supports_capability_by_id()
    return true
  end
  function device:send() end
  function device:get_manufacturer()
    return "test"
  end
  function device:get_model()
    return "test"
  end
  function device:send_to_component() end
  all[#all + 1] = device
  return device
end

-- What the circadian control shows now: the last value emitted for it.
local function shown(device)
  local value
  for _, e in ipairs(device.events) do
    if e.name:sub(-#"circadian.circadian") == "circadian.circadian" then
      value = e.value
    end
  end
  return value
end

local function with_circadian(device)
  dimmer.circadian_Light_handler(driver, device, { args = { value = "Active" } })
  return device
end

-- The group's child device starts the effect: each light that mirrors the group gets it, then the parent runs the timer.
local function start_group_effect(parent, lights)
  local child = new_device(parent.id .. "-child", "Active", true)
  function parent:get_child_by_parent_assigned_key()
    return child
  end
  for _, light in ipairs(lights) do
    if light:get_field("mirror_group_function") == "Active" then
      dimmer.color_Changing_handler(driver, light, { args = { value = "Active" } })
    end
  end
  dimmer.color_Changing_timer_on(driver, parent, { args = {} }, true)
end

-- 1. Another light in the group: the effect is still coloring it after a color set.
all = {}
local parent = with_circadian(new_device("parent", "Active"))
local other = with_circadian(new_device("other", "Active"))
start_group_effect(parent, { parent, other })
dimmer.circadian_end_session(driver, other)
assert(
  shown(other) == "Active",
  "other light: circadian shows " .. tostring(shown(other)) .. " during the group effect"
)
dimmer.circadian_end_session(driver, parent)
assert(shown(parent) == "Active", "mirroring parent: circadian shows " .. tostring(shown(parent)))

-- 2. A parent that doesn't mirror its own group: the effect isn't coloring it.
all = {}
parent = with_circadian(new_device("parent", "Inactive"))
other = with_circadian(new_device("other", "Active"))
dimmer.circadian_end_session(driver, parent) -- a color set pauses circadian before the effect starts
assert(shown(parent) == "Inactive", "setup: the pause shows Inactive")
start_group_effect(parent, { parent, other })
assert(shown(parent) == "Inactive", "non-mirroring parent: starting the group effect showed circadian Active")
dimmer.circadian_end_session(driver, parent)
assert(shown(parent) == "Inactive", "non-mirroring parent: circadian shows Active after a color set")
dimmer.circadian_end_session(driver, other)
assert(shown(other) == "Active", "other light with a non-mirroring parent: circadian shows " .. tostring(shown(other)))

-- 3. A light outside any group running its own effect keeps circadian Active through a color set.
all = {}
local single = with_circadian(new_device("single", "Inactive"))
single.preferences.onOffGroup = 0
dimmer.color_Changing_handler(driver, single, { args = { value = "Active" } })
dimmer.color_Changing_timer_on(driver, single, { args = {} }, false)
dimmer.circadian_end_session(driver, single)
assert(shown(single) == "Active", "single light: circadian shows " .. tostring(shown(single)))
print("ok")
