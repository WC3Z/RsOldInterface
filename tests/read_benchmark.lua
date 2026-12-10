-- Counts what the plugin reads from the game, in a fake game shaped roughly like the HUD: sixty
-- interfaces of two hundred components, some closed, some with hidden tabs and rows the game
-- created. Not a test: it prints, for a few situations, the reads per update and what they'd cost
-- (from the cost of each kind of read, as measured in game), in total and for each of the
-- plugin's steps. The mix of components is a guess, so compare versions with it rather than
-- taking the numbers as the game's:
--
--   cd tests && npm run benchmark             the working tree
--   cd tests && npm run benchmark -- <dir>    another copy of the plugin (a folder with src/ in it)
package.path = "./?.lua;" .. package.path
local reads = {}
current_step = "start"
local by_step = {}
local cost
local function count(name)
  reads[name] = (reads[name] or 0) + 1
  by_step[current_step] = (by_step[current_step] or 0) + (cost and cost[name] or 250)
end
local subs = { Logic = {}, Draw = {}, KeyDown = {}, ServerLogic = {} }
Event = {}
for name, list in pairs(subs) do
  Event[name] = { Subscribe = function (n, f) list[n] = f end, Unsubscribe = function (n) list[n] = nil end }
end
ui = { ComponentType = { LINE = "LINE", MODEL = "MODEL", RECTANGLE = "RECTANGLE", LABEL = "LABEL", SPRITE = "SPRITE", BUTTON = "BUTTON", CHECK = "CHECK", LIST = "LIST", INPUTFIELD = "INPUTFIELD", SLIDER = "SLIDER", COMBO = "COMBO", CAROUSEL = "CAROUSEL", PAGED_CAROUSEL = "PAGED_CAROUSEL", RADIO_GROUP = "RADIO_GROUP", LAYER = "LAYER", PANEL = "PANEL", GRID = "GRID", PAGED_LAYER = "PAGED_LAYER", GROUP_BOX = "GROUP_BOX" } }
local names = { [100] = "RS3_CHILD_HEADER_TILE", [101] = "RS3_BTN_MAIN_NEUTRAL_0", [102] = "RS3_BTN_MAIN_NEUTRAL_1", [103] = "RS3_PARENT_FRAME_SIDE_TILE" }
id = { Sprite = { FromID = function (i) return names[i] end }, Interface = setmetatable({ FromID = function (i) return "IF" .. i end }, { __index = function () return nil end }) }
for i, n in pairs(names) do id.Sprite[n] = i end
Plugin = { resources = { frames = { RS3_CHILD_HEADER_TILE = "a", RS3_BTN_MAIN_NEUTRAL_0 = "b", RS3_BTN_MAIN_NEUTRAL_1 = "c", RS3_PARENT_FRAME_SIDE_TILE = "d" } } }
local function enum(values)
  local e = { values = {} }
  for slot, colour in pairs(values) do e.values[#e.values + 1] = { slot, colour } end
  function e:GetOutputValue(slot) return values[slot] end
  return e
end
config = { Enum = {
  TOPLEVEL_V2_SKIN_COLOUR_NORMAL = enum({ [0] = 0xF0BE79, [3] = 0xE3D7CF, [12] = 0x24211E, [20] = 0x372D1E }),
  TOPLEVEL_V2_SKIN_COLOUR_MOBILE = enum({ [0] = 0xD9DBA9, [3] = 0xA1EAFC, [12] = 0x152648, [20] = 0x482608 }),
} }
Mouse = { IsAvailable = function () return true end, GetX = function () return 400 end, GetY = function () return 300 end }

-- Deterministic pseudo-random numbers, the same for both versions.
local seed = 12345
local function random(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n end

-- A component: reads go through a proxy that counts them; visibleGlobal follows the parents.
local function component(data, parent)
  data.parent_data = parent
  data.x, data.y, data.width, data.height = 0, 0, 30, 20
  local proxy = {}
  data.proxy = proxy
  local function shows(d) while d do if d.hidden then return false end d = d.parent_data end return true end
  return setmetatable(proxy, {
    __index = function (_, k)
      if k == "IterateDynamicComponents" then
        if not data.children then return nil end
        return function (_, callback) count("IterateDynamicComponents") for _, child in ipairs(data.children) do count("created component handed over") if callback(child.proxy) then break end end end
      end
      count(k)
      if k == "visibleGlobal" then return shows(data) end
      if k == "xyGlobal" then return { x = data.gx, y = data.gy } end
      if k == "parentStatic" or k == "parent" then return data.parent_data and data.parent_data.proxy or nil end
      return data[k]
    end,
    __newindex = function (_, k, v)
      count("write " .. k)
      if k == "sprite" then data.spriteID = type(v) == "number" and v or -1 else data[k] = v end
    end,
  })
end
local loaded = {}
local all = {}
local function make(iface, static, ctype, parent)
  local d = { interfaceID = iface, staticID = static, categoryID = -1, dynamicID = -1, type = ctype, gx = random(1600), gy = random(900) }
  if ctype == "SPRITE" then d.spriteID = ({ 100, 101, 103, 999, 999, 999 })[random(6) + 1]; d.rgb = 0xFFFFFF end
  if ctype == "LABEL" then d.rgb = ({ 0xF0BE79, 0xE3D7CF, 0xFFFFFF, 0xFFFFFF })[random(4) + 1]; d.content = "text" end
  if ctype == "RECTANGLE" then d.rgb = ({ 0x24211E, 0x000000, 0x101010 })[random(3) + 1] end
  if ctype == "LAYER" then d.children = {} end
  component(d, parent)
  loaded[iface][static] = d
  all[#all + 1] = d
  return d
end
local leaf_types = { "SPRITE", "SPRITE", "SPRITE", "SPRITE", "LABEL", "LABEL", "LABEL", "RECTANGLE", "MODEL", "LINE", "MODEL" }
local interface_count, statics_per_interface = 60, 200
for n = 1, interface_count do
  local iface = 100 + n * 7
  loaded[iface] = {}
  local root = make(iface, 0, "LAYER", nil)
  root.hidden = n % 5 < 2 -- two in five interfaces are closed windows
  local layers = { root }
  for static = 1, statics_per_interface - 1 do
    local parent = layers[random(#layers) + 1]
    if random(5) == 0 then
      local layer = make(iface, static, "LAYER", parent)
      layer.hidden = random(4) == 0 -- tabs that aren't open
      layers[#layers + 1] = layer
      -- some layers hold rows the game created
      if random(4) == 0 then
        for dyn = 0, 5 + random(10) do
          local row = { interfaceID = iface, staticID = static, categoryID = 0, dynamicID = dyn, type = dyn % 3 == 0 and "LABEL" or "SPRITE", gx = random(1600), gy = random(900), spriteID = dyn % 2 == 0 and 101 or 999, rgb = 0xFFFFFF, content = "row" }
          component(row, layer)
          layer.children[#layer.children + 1] = row
        end
      end
    else
      local leaf = make(iface, static, leaf_types[random(#leaf_types) + 1], parent)
      leaf.hidden = random(10) == 0
    end
  end
end
ui.Interfaces = {
  GetInterface = function (_, i) count("GetInterface") return loaded[i] and { id = i } or nil end,
  GetComponent = function (_, i, s, cat, dyn)
    local c = loaded[i] and loaded[i][s]
    if cat == nil or cat == -1 then count("GetComponent (static)") return c and c.proxy end
    count("GetComponent (created)")
    for _, child in ipairs(c and c.children or {}) do
      if child.categoryID == cat and child.dynamicID == dyn then return child.proxy end
    end
    return nil
  end,
}
local function logic() for _, f in pairs(subs.Logic) do f({}) end end
local function draw() for _, f in pairs(subs.Draw) do f({}) end end
local function packet() for _, f in pairs(subs.ServerLogic) do f() end end

local swapper = require("src/game/sprite_swapper")
local groups = require("src/game/sprite_groups")
local errors = 0
local real_print = print
print = function (text) if tostring(text):find("error") then errors = errors + 1; real_print(text) end end
swapper.start(groups.names(function () return true end))
logic() draw()
local startup = reads
reads = {}
-- Settle: the start counts as busy for a while.
for update = 1, 400 do logic() draw() draw() end
-- What a read costs in nanoseconds, as measured in game (the ones not listed count as 250).
cost = { ["GetInterface"] = 68, ["GetComponent (static)"] = 325, ["GetComponent (created)"] = 590, ["created component handed over"] = 300,
  visibleGlobal = 461, type = 287, spriteID = 129, rgb = 234, interfaceID = 239 }
local function report(title, counted, updates)
  local keys = {}
  for k in pairs(counted) do keys[#keys + 1] = k end
  table.sort(keys)
  local total, ns = 0, 0
  local lines = {}
  for _, k in ipairs(keys) do
    total = total + counted[k]
    ns = ns + counted[k] * (cost[k] or 250)
    lines[#lines + 1] = string.format("%s=%.1f", k, counted[k] / updates)
  end
  real_print(string.format("%s: %.0f reads/update, ~%.0f us/update | %s", title, total / updates, ns / updates / 1000, table.concat(lines, ", ")))
end
local function run(title, updates, each_update)
  reads = {}
  by_step = {}
  local worst = 0
  for update = 1, updates do
    local before = 0
    for _, n in pairs(reads) do before = before + n end
    current_step = "in the update"
    logic()
    if each_update then each_update(update) end
    draw() draw()
    local after = 0
    for _, n in pairs(reads) do after = after + n end
    worst = math.max(worst, after - before)
  end
  report(title, reads, updates)
  local steps = {}
  for step, ns in pairs(by_step) do steps[#steps + 1] = string.format("%s %.0f", step, ns / updates / 1000) end
  table.sort(steps)
  real_print("   us/update by step: " .. table.concat(steps, " | "))
  real_print(string.format("   busiest update: %d reads", worst))
end
report("startup", startup, 1)
run("standing still, nothing from the server", 600)
run("standing still, a packet every 30 updates", 600, function (update) if update % 30 == 0 then packet() end end)
run("a packet every 5 updates (busy place)", 600, function (update) if update % 5 == 0 then packet() end end)
-- hovering: the game gives a button near the mouse its hover sprite now and then
local near = nil
for _, d in ipairs(all) do
  if d.type == "SPRITE" and d.spriteID == -1 and not d.hidden and d.proxy.visibleGlobal then d.gx, d.gy = 395, 295; near = d; break end
end
run("hovering a button, a packet every 30 updates", 600, function (update)
  if update % 30 == 0 then packet() end
  if near and update % 40 < 20 then near.spriteID = 102 end
end)
local swapped, swappable = 0, 0
for _, d in ipairs(all) do
  if d.type == "SPRITE" then
    if d.spriteID == -1 then swapped = swapped + 1 elseif names[d.spriteID] then swappable = swappable + 1 end
  end
end
real_print(string.format("swapped static sprites: %d, left unswapped: %d, errors: %d", swapped, swappable, errors))
swapper.stop()
