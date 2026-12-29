-- Author: Vinicius M. Longaray
--
-- Check for more info: https://wiki.hyprland.org/Configuring/
--

--------------------
---- MONITORS ----
--------------------

-- Define output monitors
local primary = "DP-3"
local secondary = "DP-2"

hl.monitor({
  output = primary,
  mode = "2560x1440@240",
  position = "1080x0",
  scale = 1,
})

hl.monitor({
  output = secondary,
  mode = "preferred",
  position = "0x0",
  scale = 1,
  transform = 1,
})

-- Portable third monitor lives in portable.lua (loaded below, after keybind helpers)

-- hl.monitor({ output = "", mode = "highrr", position = "auto", scale = 1 }) -- auto find monitor

---------------------
---- BASE CONFIG ----
---------------------

hl.config({
  xwayland = {
    force_zero_scaling = true,
    use_nearest_neighbor = false,
    enabled = true,
  },

  debug = {
    disable_logs = true,
  },

  ecosystem = {
    no_update_news = true,
  },

  cursor = {
    no_hardware_cursors = true,
  },

  render = {
    cm_auto_hdr = 0,
  },
})

-------------------
---- PLUGINS ----
-------------------

hl.config({
  plugin = {
    -- easymotion = {
    --   textsize = 45,
    --   textcolor = "rgba(ffffffff)",
    --   bgcolor = "rgba(000000ff)",
    --   bordersize = 50,
    --   bordercolor = "rgba(000000ff)",
    --   textfont = "JetBrainsMono NF",
    -- },
  },
})

------------------------
---- EVENT HANDLING ----
------------------------

-- Apps whose launcher usage count is removed whenever Noctalia (re)starts
local launcher_ignore = { "microsoft-edge" }

local function start_noctalia()
  local dir = os.getenv("HOME") .. "/.local/state/noctalia/"
  local ignore = '["' .. table.concat(launcher_ignore, '","') .. '"]'
  -- Entries are keyed by full .desktop path; match on the basename without extension
  local keep = '(split("/") | last | rtrimstr(".desktop")) as $id | $ign | index($id) | not'
  local function prune(file, filter)
    local f = dir .. file
    return string.format("jq --argjson ign '%s' '%s' %s > %s.tmp && mv %s.tmp %s", ignore, filter, f, f, f, f)
  end
  hl.exec_cmd(table.concat({
    "killall -q noctalia; while pgrep -x noctalia >/dev/null; do sleep 0.1; done",
    prune("usage_counts.json", ".Applications |= with_entries(select(.key | " .. keep .. "))"),
    prune("recently_used.json", ".Applications |= map(select(" .. keep .. "))"),
    "exec noctalia",
  }, "; "))
end

-- Execute initial programs once on startup (exec-once equivalent)
hl.on("hyprland.start", function()
  hl.exec_cmd("hyprpaper")
  hl.exec_cmd("hypridle")
  hl.exec_cmd("qpwgraph -m")

  hl.exec_cmd("sleep 1 && hyprpm reload -n")

  -- workaround with xwayland applications
  hl.exec_cmd("fcitx5")

  hl.exec_cmd("systemctl --user start hyprpolkitagent")

  hl.exec_cmd("xembedsniproxy")
  start_noctalia()

  -- programs for special workspaces
  hl.exec_cmd("kitty --title dropdown-terminal -e zsh -o 'ignoreeof'")
  -- Wait for PipeWire, then respawn spectrum whenever it exits so the window survives Ctrl-C
  hl.exec_cmd(
    "kitty --title dropdown-player -e zsh -c 'trap : INT; until wpctl inspect @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1; do sleep 0.5; done; while true; do spectrum -v; sleep 0.5; done'"
  )
end)

-- Execute programs on every config reload (exec equivalent)
hl.on("config.reloaded", function()
  start_noctalia()
  hl.exec_cmd("killall hyprpaper; hyprpaper")
end)

-- Resize and center the dropdown on whichever monitor is active when toggled
local dropdown_w_pct = 0.5
local dropdown_h_pct = 0.5

hl.on("window.active", function(w)
  if w == nil or w.workspace == nil or not w.workspace.name:match("^special:") then
    return
  end

  -- Defer to the next tick: resizing synchronously inside the focus event
  -- fired by toggle_special crashes Hyprland 0.56.2 in CSpace::resizeTarget.
  hl.timer(function()
    local mon = hl.get_active_monitor()
    if mon == nil then
      return
    end

    local new_w = math.floor((mon.width / mon.scale) * dropdown_w_pct)
    local new_h = math.floor((mon.height / mon.scale) * dropdown_h_pct)

    hl.dispatch(hl.dsp.window.resize({ x = new_w, y = new_h, window = w }))
    hl.dispatch(hl.dsp.window.center({ window = w }))
  end, { timeout = 1, type = "oneshot" })
end)

-- Moving a grouped window drags its whole group along, so take it out of the group first
local function leave_group(w)
  if w.group ~= nil then
    w.group:remove(w)
  end
end

-- Only the dropdowns may live in special workspaces: send any other window that opens in or is
-- moved to one to the regular workspace behind it
local function evict_from_special(w)
  if w == nil or w.workspace == nil or not w.workspace.special or w.initial_title:match("^dropdown%-") then
    return
  end

  -- Deferred for the same reason as the resize above
  hl.timer(function()
    local mon = w.monitor or hl.get_active_monitor()
    if mon == nil or mon.active_workspace == nil then
      return
    end
    leave_group(w)
    hl.dispatch(hl.dsp.window.move({ workspace = mon.active_workspace.id, window = w }))
  end, { timeout = 1, type = "oneshot" })
end

hl.on("window.open", evict_from_special)
hl.on("window.move_to_workspace", evict_from_special)

-- The reverse: send a dropdown that leaves its special workspace back to it, floating again
local function return_dropdown(w)
  local name = w ~= nil and w.initial_title:match("^dropdown%-(.+)$")
  local home = ({ terminal = "special:dropdown", player = "special:player" })[name]
  if home == nil or w.workspace == nil or w.workspace.name == home then
    return
  end

  hl.timer(function()
    leave_group(w)
    hl.dispatch(hl.dsp.window.move({ workspace = home, window = w, follow = false }))
    hl.dispatch(hl.dsp.window.float({ action = "enable", window = w }))
  end, { timeout = 1, type = "oneshot" })
end

hl.on("window.move_to_workspace", return_dropdown)

-- Map window class+title -> workspace name
local class_names = {
  { class = "brave", name = "web" },
  { class = "obsidian", name = "notes" },
  { class = "mpv", title = "^camera", name = "camera" },
  { class = "jellyfin", name = "jellyfin" },
}

local function match_window_name(w)
  for _, rule in ipairs(class_names) do
    local class_ok = rule.class == nil or w.class:match(rule.class)
    local title_ok = rule.title == nil or w.title:match(rule.title)
    if class_ok and title_ok then
      return rule.name
    end
  end
  return nil
end

local function auto_rename_workspace(w)
  -- skip any scratchpads
  if w == nil or w.workspace == nil or w.workspace.name:match("^special:") then
    return
  end

  local name = match_window_name(w)
  if name == nil then
    return
  end

  -- Only rename if workspace has no custom name yet
  local current = w.workspace.name:match("^%d+:(.+)$")
  if current ~= nil then
    return
  end

  hl.dispatch(hl.dsp.workspace.rename({
    workspace = w.workspace.id,
    name = tostring(w.workspace.id) .. ":" .. name,
  }))
end

hl.on("window.open", auto_rename_workspace)
hl.on("window.move_to_workspace", auto_rename_workspace)

--------------------------
---- DEFAULT PROGRAMS ----
--------------------------

local terminal = "kitty"
local file_manager = "nemo"

local ipc = "noctalia msg panel-toggle "
local launcher = ipc .. "launcher"
local control_center = ipc .. "control-center"
local window_picker = os.getenv("HOME") .. "/.local/bin/window-switcher.sh"

------------------------------
---- ENVIRONMENT VARIABLES ----
------------------------------

local envs = {
  XCURSOR_SIZE = "24",
  QT_QPA_PLATFORMTHEME = "qt5ct",
  LIBVA_DRIVER_NAME = "nvidia",
  __GLX_VENDOR_LIBRARY_NAME = "nvidia",
  -- Check info from https://wiki.hyprland.org/Configuring/Multi-GPU
  WLR_DRM_DEVICES = "/dev/dri/card0:/dev/dri/card1",
}

for key, value in pairs(envs) do
  hl.env(key, value)
end

---------------
---- INPUT ----
---------------

hl.config({
  input = {
    --kb_layout  = "br",
    --kb_variant = "abnt2",
    kb_layout = "us",
    kb_variant = "intl",
    kb_model = "",
    kb_options = "",
    kb_rules = "",

    follow_mouse = 1,
    sensitivity = 0, -- -1.0 - 1.0, 0 means no modification.

    touchpad = {
      natural_scroll = false,
    },
  },
})

-----------------------
---- LOOK AND FEEL ----
-----------------------

hl.config({
  general = {
    gaps_in = 5,
    gaps_out = 10,

    -- border_size = 2,

    col = {
      -- active_border   = { colors = {"rgba(7aa2f7ee)", "rgba(907af7ee)"}, angle = 45 },
      active_border = { colors = { "rgba(73dacaee)", "rgba(bb9af7ee)" }, angle = 90 },
      inactive_border = "rgba(595959aa)",
    },

    layout = "master",

    allow_tearing = false,
    resize_on_border = true,
    no_focus_fallback = true,
  },

  decoration = {
    rounding = 5,

    blur = {
      enabled = false,
      size = 3,
      passes = 2,
      vibrancy = 0.1696,
      -- new_optimizations = true,
      -- xray = true,
      -- ignore_opacity = true,
      -- noise = 0.3,
      -- brightness = 0.90,
    },

    shadow = {
      enabled = true,
      range = 12,
      render_power = 3,
      color = "rgba(1a1a1aee)",
    },
  },

  animations = {
    enabled = true,
  },

  group = {
    -- indicator and border colors come from the Noctalia theme
    groupbar = {
      -- replaced by the vinicius/group-sidebar Noctalia plugin
      enabled = false,
      font_family = "JetBrainsMono NF",
      font_size = 12,
      font_weight_active = "bold",
      font_weight_inactive = "normal",
      text_color = "rgb(c0caf5)",
      text_color_inactive = "rgb(8089b3)",

      height = 18,
      indicator_height = 2,
      rounding = 1,
      gaps_in = 4,
      gaps_out = 2,
      gradients = false,
      keep_upper_gap = false,
    },
  },

  misc = {
    force_default_wallpaper = 0,
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    mouse_move_enables_dpms = true,
    key_press_enables_dpms = true,
    enable_swallow = true,
    swallow_regex = "^(kitty)$",
    -- a swallowed dropdown would follow its child out of the special workspace
    swallow_exception_regex = "^dropdown-.*$",
    initial_workspace_tracking = 0,
    on_focus_under_fullscreen = 2,
  },
})

-- Animation curves
-- See https://wiki.hyprland.org/Configuring/Advanced-and-Cool/Animations/
hl.curve("md3_decel", { type = "bezier", points = { { 0.05, 0.9 }, { 0.1, 1.05 } } })
hl.curve("fluent_decel", { type = "bezier", points = { { 0, 0.2 }, { 0.4, 1 } } })

-- Animation effects
hl.animation({ leaf = "windows", enabled = true, speed = 3, bezier = "md3_decel" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 7, bezier = "default", style = "popin 80%" })
hl.animation({ leaf = "border", enabled = true, speed = 10, bezier = "default" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 8, bezier = "default" })
hl.animation({ leaf = "fade", enabled = true, speed = 2.5, bezier = "fluent_decel" })
hl.animation({ leaf = "fadeLayersIn", enabled = false })
hl.animation({ leaf = "layersIn", enabled = true, speed = 2, bezier = "fluent_decel" })
hl.animation({
  leaf = "workspaces",
  enabled = true,
  speed = 3,
  bezier = "fluent_decel",
  style = "slidefade 30%",
})
hl.animation({
  leaf = "specialWorkspace",
  enabled = true,
  speed = 2,
  bezier = "fluent_decel",
  style = "slidefadevert 10%",
})

---------------------------------
---- WORKSPACE & WINDOW RULES ----
---------------------------------

-- Setup all workspaces
for i = 1, 10 do
  hl.workspace_rule({ workspace = tostring(i), monitor = primary, layout = "master" })
end
-- Secondary monitor is vertical, so stack windows top to bottom in equal rows
-- Super+Y flips a workspace between rows and columns
local rows_layout = require("rows")(hl)
for i = 11, 20 do
  hl.workspace_rule({ workspace = tostring(i), monitor = secondary, layout = rows_layout })
end
-- On-demand workspaces created by window-switcher.sh (31+) always open on the primary monitor
for i = 31, 130 do
  hl.workspace_rule({ workspace = tostring(i), monitor = primary, layout = "master" })
end

-- Ref https://wiki.hypr.land/Configuring/Basics/Workspace-Rules/
-- "Smart gaps" / "No gaps when only"
hl.workspace_rule({ workspace = "w[tv1]", gaps_out = 0, gaps_in = 0 })
hl.workspace_rule({ workspace = "f[1]", gaps_out = 0, gaps_in = 0 })
hl.window_rule({
  name = "no-gaps-wtv1",
  match = { float = false, workspace = "w[tv1]" },
  border_size = 0,
  rounding = 0,
})
hl.window_rule({
  name = "no-gaps-f1",
  match = { float = false, workspace = "f[1]" },
  border_size = 0,
  rounding = 0,
})

-- Dropdown terminal
hl.window_rule({
  name = "dropdown-terminal",
  match = { class = "^(kitty)$", title = "^(dropdown-terminal)$" },
  float = true,
  workspace = "special:dropdown silent",
  stay_focused = true,
})

-- Dropdown player
hl.window_rule({
  name = "dropdown-player",
  match = { class = "^(kitty)$", title = "^(dropdown-player)$" },
  float = true,
  workspace = "special:player silent",
  stay_focused = true,
})

-- Rofi pops in place instead of sliding in from a screen edge
hl.layer_rule({
  name = "rofi",
  match = { namespace = "^(rofi)$" },
  animation = "popin 92%",
})

-- Volume control
hl.window_rule({
  name = "volume-control",
  match = { class = "^(pavucontrol)$" },
  float = true,
  size = { "monitor_w * 0.6", "monitor_h * 0.6" },
  center = true,
})

-- Portal file pickers: GTK restores its last saved size, which can overflow the monitor
hl.window_rule({
  name = "portal-file-picker",
  match = { class = "^(xdg-desktop-portal-gtk)$" },
  float = true,
  size = { "monitor_w * 0.6", "monitor_h * 0.7" },
  center = true,
})

-- RTSP streams from mpv
hl.window_rule({
  name = "camera",
  match = { class = "^(mpv)$", title = "^(camera-.*)$" },
  workspace = "10",
  focus_on_activate = true,
})

-- Jellyfin starts fullscreen and requests an output itself (lands on the portable monitor);
-- ignore that so it stays on the monitor it was opened from, and open it maximized
-- (keeps the bar) while the app still believes it is fullscreen
hl.window_rule({
  name = "jellyfin-fullscreen",
  match = { class = "^(org\\.jellyfin\\.JellyfinDesktop)$" },
  suppress_event = "fullscreenoutput",
  fullscreen_state = "1 2",
})

-- Path of Exile 2 asks for fullscreen in borderless mode; ignore it so the game tiles
hl.window_rule({
  name = "poe2-windowed",
  match = { class = "^(steam_app_2694490)$" },
  suppress_event = "fullscreen maximize fullscreenoutput",
  tile = true,
  monitor = primary,
})

-- Exiled Exchange 2 overlay must float to be drawn above the tiled game
hl.window_rule({
  name = "exiled-exchange-2",
  match = { class = "^(exiled-exchange-2)$" },
  float = true,
  border_size = 0,
  no_shadow = true,
  no_blur = true,
})

-- Brave extension popouts (class is brave-<extension-id>-<profile>)
hl.window_rule({
  name = "brave-extension-popout",
  match = { class = "^(brave-[a-p]{32}-.*)$" },
  float = true,
  center = true,
})

-- Windows marked to be grouped together (see group_marked)
hl.window_rule({
  name = "marked-for-group",
  match = { tag = "marked" },
  border_color = "rgb(ff9e64) rgb(ff9e64)", -- active, inactive
})

--------------------------
---- CUSTOM FUNCTIONS ----
--------------------------

local ROFI_THEME_DIR = os.getenv("HOME") .. "/.config/rofi/tokyo"

-- Custom command helpers
local function is_dropdown()
  local w = hl.get_active_window()
  return w ~= nil and (w.title == "dropdown-terminal" or w.title == "dropdown-player")
end

local function killactive()
  if not is_dropdown() then
    hl.dispatch(hl.dsp.window.close())
  end
end

local function set_fullscreen()
  if is_dropdown() then
    hl.dispatch(hl.dsp.window.fullscreen({ action = "toggle" }))
    hl.dispatch(hl.dsp.window.float({ action = "toggle" }))
  else
    hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 1, client = 2, action = "toggle" }))
  end
end

-- Rename the active workspace interactively via rofi, or apply a preset name
local function rename_workspace(preset_name)
  -- Ignore when the dropdown terminal is the focused window
  local win = hl.get_active_window()
  if win ~= nil and win.workspace.name:match("^special:") then
    return
  end

  local ws = hl.get_active_workspace()
  if ws == nil then
    return
  end

  local id = ws.id
  local name = (ws.name:match("^%d+:(.+)$") or ""):match("^%s*(.-)%s*$")

  local output
  if preset_name ~= nil then
    if name ~= "" then
      return
    end -- already named, skip silently
    output = preset_name
  else
    -- Run rofi asynchronously to avoid blocking Hyprland's compositor thread.
    -- Dynamic values (id, name, theme dir) are passed as env vars so the
    -- bash -c script stays static and no quoting gymnastics are needed.
    -- hyprctl dispatch expects a Lua expression (not positional args).
    local safe_name = "'" .. name:gsub("'", "'\\''") .. "'"
    local safe_theme = "'" .. ROFI_THEME_DIR:gsub("'", "'\\''") .. "'"
    os.execute(
      string.format(
        "WSID=%d WSFILTER=%s WSTHEME=%s bash -c '"
          .. 'output=$(rofi -theme "$WSTHEME/renameworkspace.rasi" -dmenu -lines 0 -p "Rename workspace:" -filter "$WSFILTER"); '
          .. "[ $? -ne 0 ] && exit 0; "
          .. 'if [ -z "$output" ]; then '
          .. 'hyprctl dispatch "hl.dsp.workspace.rename({ workspace = $WSID, name = \\"$WSID\\" })"; '
          .. "else "
          .. 'hyprctl dispatch "hl.dsp.workspace.rename({ workspace = $WSID, name = \\"$WSID:$output\\" })"; '
          .. "fi' &",
        id,
        safe_name,
        safe_theme
      )
    )
    return
  end

  if output == "" then
    hl.dispatch(hl.dsp.workspace.rename({ workspace = id, name = tostring(id) }))
  else
    hl.dispatch(hl.dsp.workspace.rename({ workspace = id, name = tostring(id) .. ":" .. output }))
  end
end

-- Move active window to a specific workspace. If the source workspace had a custom name and the
-- window was the only one there, carry that name over to the target workspace (unless it already
-- has a custom name)
local function move_to(target)
  local old_ws = hl.get_active_workspace()
  if old_ws == nil or is_dropdown() then
    return
  end

  -- Snapshot all values before any dispatch: old_ws may be a live proxy and fields like .windows
  -- can change once the move executes.
  local win_count = old_ws.windows
  local custom_name = old_ws.name:match("^%d+:(.+)$")
  local target_ws = hl.get_workspace(tostring(target))
  local target_custom = target_ws and target_ws.name:match("^%d+:(.+)$")

  hl.dispatch(hl.dsp.window.move({ workspace = target }))

  if custom_name and win_count == 1 and not target_custom then
    hl.dispatch(hl.dsp.workspace.rename({
      workspace = tostring(target),
      name = tostring(target) .. ":" .. custom_name,
    }))
  end
end

-- Move active window to the next empty workspace, carrying the name as above
local function move_to_empty()
  local old_ws = hl.get_active_workspace()
  if old_ws == nil or is_dropdown() then
    return
  end

  -- Snapshot before any dispatch (same live-proxy concern as move_to).
  local win_count = old_ws.windows
  local old_id = old_ws.id
  local custom_name = old_ws.name:match("^%d+:(.+)$")

  -- Pre-compute the target empty workspace ID so we don't need to query state
  -- after the dispatch (which may not have resolved yet).
  local empty_id
  if custom_name and win_count == 1 then
    for i = 1, 100 do
      if i ~= old_id then
        local ws = hl.get_workspace(tostring(i))
        if ws == nil or ws.windows == 0 then
          empty_id = i
          break
        end
      end
    end
  end

  hl.dispatch(hl.dsp.window.move({ workspace = "empty" }))

  if empty_id then
    hl.dispatch(hl.dsp.workspace.rename({
      workspace = empty_id,
      name = tostring(empty_id) .. ":" .. custom_name,
    }))
  end
end

-- Merge every marked window on the active workspace into one group, then clear the marks.
-- The active window's group is reused when it is marked, otherwise the first marked window's.
local function group_marked()
  local ws = hl.get_active_workspace()
  if ws == nil then
    return
  end

  local marked = hl.get_windows({ tag = "marked", workspace = ws.id })
  if #marked == 0 then
    return
  end

  local active = hl.get_active_window()
  local anchor = marked[1]
  for _, w in ipairs(marked) do
    if active ~= nil and w.address == active.address then
      anchor = w
    end
  end

  if anchor.group == nil then
    hl.dispatch(hl.dsp.focus({ window = anchor }))
    hl.dispatch(hl.dsp.group.toggle())
  end

  local group = hl.get_window("address:" .. anchor.address).group
  if group == nil then
    return
  end
  for _, w in ipairs(marked) do
    if w.group == nil then
      group:add(w)
    end
    hl.dispatch(hl.dsp.window.tag({ tag = "-marked", window = w }))
  end
end

---------------------
---- KEYBINDINGS ----
---------------------

local main_mod = "SUPER"

-- General binds
hl.bind(main_mod .. " + Return", hl.dsp.exec_cmd(terminal))
hl.bind(main_mod .. " + SHIFT + Q", killactive)
hl.bind(main_mod .. " + SHIFT + R", hl.dsp.exec_cmd("hyprctl reload"))
hl.bind(main_mod .. " + CTRL + L", hl.dsp.exec_cmd("hyprlock"))
hl.bind(main_mod .. " + E", hl.dsp.exec_cmd(file_manager))
hl.bind(main_mod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(main_mod .. " + D", hl.dsp.exec_cmd(launcher))
hl.bind(main_mod .. " + S", hl.dsp.exec_cmd(control_center))
hl.bind(main_mod .. " + U", function()
  rename_workspace()
end)
hl.bind(main_mod .. " + F", set_fullscreen)
-- Also handled by the rows layout in rows.lua
hl.bind(main_mod .. " + Y", hl.dsp.layout("orientationcycle left top"))
hl.bind(main_mod .. " + SHIFT + Return", hl.dsp.layout("swapwithmaster"))
hl.bind(main_mod .. " + I", hl.dsp.layout("addmaster"))
hl.bind(main_mod .. " + SHIFT + I", hl.dsp.layout("removemaster"))
hl.bind(main_mod .. " + TAB", hl.dsp.exec_cmd(window_picker))
hl.bind(main_mod .. " + G", hl.dsp.group.toggle())
hl.bind(main_mod .. " + CTRL + G", hl.dsp.window.tag({ tag = "marked" }))
hl.bind(main_mod .. " + SHIFT + G", group_marked)
hl.bind(main_mod .. " + N", hl.dsp.group.next())
hl.bind(main_mod .. " + P", hl.dsp.group.prev())
hl.bind(main_mod .. " + T", hl.dsp.workspace.toggle_special("dropdown"))
-- hl.bind(main_mod .. " + T", hl.dsp.window.move({ workspace = "special:dropdown" }))
hl.bind(main_mod .. " + M", hl.dsp.workspace.toggle_special("player"))
hl.bind(main_mod .. " + O", function()
  rename_workspace("notes")
  hl.dispatch(hl.dsp.exec_cmd("obsidian"))
end)
hl.bind(main_mod .. " + Escape", hl.dsp.exec_cmd("noctalia msg notification-clear-active"))
hl.bind(main_mod .. " + SHIFT + Escape", hl.dsp.exec_cmd("noctalia msg notification-invoke-latest"))

-- Move focus with mainMod + arrow keys
hl.bind(main_mod .. " + left", hl.dsp.focus({ direction = "l" }))
hl.bind(main_mod .. " + right", hl.dsp.focus({ direction = "r" }))
hl.bind(main_mod .. " + up", hl.dsp.focus({ direction = "u" }))
hl.bind(main_mod .. " + down", hl.dsp.focus({ direction = "d" }))

-- Move focus with mainMod + hjkl
hl.bind(main_mod .. " + h", hl.dsp.focus({ direction = "l" }))
hl.bind(main_mod .. " + l", hl.dsp.focus({ direction = "r" }))
hl.bind(main_mod .. " + k", hl.dsp.focus({ direction = "u" }))
hl.bind(main_mod .. " + j", hl.dsp.focus({ direction = "d" }))

-- Move active window to a direction
hl.bind(main_mod .. " + SHIFT + h", hl.dsp.window.move({ direction = "l" }))
hl.bind(main_mod .. " + SHIFT + l", hl.dsp.window.move({ direction = "r" }))
hl.bind(main_mod .. " + SHIFT + k", hl.dsp.window.move({ direction = "u" }))
hl.bind(main_mod .. " + SHIFT + j", hl.dsp.window.move({ direction = "d" }))
hl.bind(main_mod .. " + SHIFT + left", hl.dsp.window.move({ direction = "l" }))
hl.bind(main_mod .. " + SHIFT + right", hl.dsp.window.move({ direction = "r" }))
hl.bind(main_mod .. " + SHIFT + up", hl.dsp.window.move({ direction = "u" }))
hl.bind(main_mod .. " + SHIFT + down", hl.dsp.window.move({ direction = "d" }))

-- Switch workspaces with mainMod + [0-9]
for i = 1, 9 do
  hl.bind(main_mod .. " + " .. i, hl.dsp.focus({ workspace = i }))
end
hl.bind(main_mod .. " + 0", hl.dsp.focus({ workspace = 10 }))

-- Switch workspaces with mainMod + CTRL + [0-9] (secondary monitor)
for i = 1, 9 do
  hl.bind(main_mod .. " + CTRL + " .. i, hl.dsp.focus({ workspace = 10 + i }))
end
hl.bind(main_mod .. " + CTRL + 0", hl.dsp.focus({ workspace = 20 }))

-- Move active window to a workspace with mainMod + SHIFT + [0-9]
for i = 1, 9 do
  hl.bind(main_mod .. " + SHIFT + " .. i, function()
    move_to(i)
  end)
end
hl.bind(main_mod .. " + SHIFT + 0", function()
  move_to(10)
end)

-- Move active window to a workspace with mainMod + CTRL + SHIFT + [0-9]
for i = 1, 9 do
  hl.bind(main_mod .. " + CTRL + SHIFT + " .. i, function()
    move_to(10 + i)
  end)
end
hl.bind(main_mod .. " + CTRL + SHIFT + 0", function()
  move_to(20)
end)

-- Move active window to next empty workspace
hl.bind(main_mod .. " + SHIFT + T", move_to_empty)

-- Scroll through existing workspaces with mainMod + scroll
hl.bind(main_mod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(main_mod .. " + mouse_up", hl.dsp.focus({ workspace = "e-1" }))

-- Move/resize windows with mainMod + LMB/RMB and dragging
hl.bind(main_mod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(main_mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Media control
hl.bind(
  "XF86AudioRaiseVolume",
  hl.dsp.exec_cmd("wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+"),
  { repeating = true }
)
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), { locked = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SINK@ toggle"))
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SOURCE@ toggle"))

-- Using ncspot to play from spotify via MPRIS (player name may vary, so filter dynamically)
-- local ncspot = 'sh -c "playerctl -l 2>/dev/null | grep -im1 ncspot | xargs -I{} playerctl -p {} '
local spectrum = 'sh -c "playerctl -l 2>/dev/null | grep -im1 spectrum| xargs -I{} playerctl -p {} '
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd(spectrum .. 'play-pause"'))
hl.bind("XF86AudioStop", hl.dsp.exec_cmd(spectrum .. 'stop"'))
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd(spectrum .. 'previous"'))
hl.bind("XF86AudioNext", hl.dsp.exec_cmd(spectrum .. 'next"'))

-- Brightness
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("brightnessctl set +5%"))
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl set 5%-"))

-- Screenshot
hl.bind(
  "Print",
  hl.dsp.exec_cmd(
    "grim -o "
      .. primary
      .. ' $(xdg-user-dir PICTURES)/$(date +\'%s_grim.png\'); notify-send "INFO 🧐" "Took a screenshot from primary monitor"'
  )
)
hl.bind(main_mod .. " + Print", hl.dsp.exec_cmd('wl-copy < <(grim -g "$(slurp)" -)'))
hl.bind(
  main_mod .. " + SHIFT + Print",
  hl.dsp.exec_cmd(
    "grim -o "
      .. secondary
      .. ' $(xdg-user-dir PICTURES)/$(date +\'%s_grim.png\'); notify-send "INFO 🧐" "Took a screenshot from secondary monitor"'
  )
)

-- Submap to resize window
hl.bind(main_mod .. " + R", hl.dsp.submap("resize"))

-- Lua layouts ignore window.resize, so route those through layout_msg instead
local function resize_by(x, y)
  return function()
    local ws = hl.get_active_workspace()
    if ws and ws.tiled_layout == rows_layout then
      hl.dispatch(hl.dsp.layout("resize " .. x .. " " .. y))
    else
      hl.dispatch(hl.dsp.window.resize({ x = x, y = y, relative = true }))
    end
  end
end
hl.define_submap("resize", function()
  hl.bind("right", resize_by(10, 0), { repeating = true })
  hl.bind("left", resize_by(-10, 0), { repeating = true })
  hl.bind("up", resize_by(0, -10), { repeating = true })
  hl.bind("down", resize_by(0, 10), { repeating = true })
  hl.bind("l", resize_by(10, 0), { repeating = true })
  hl.bind("h", resize_by(-10, 0), { repeating = true })
  hl.bind("k", resize_by(0, -10), { repeating = true })
  hl.bind("j", resize_by(0, 10), { repeating = true })
  hl.bind("escape", hl.dsp.submap("reset"))
end)

--------------------------------
---- CUSTOM RUNTIME LAYOUTS ----
--------------------------------

-- local home_mode = require("custom.home")
-- hl.bind(main_mod .. " + CTRL + C", function()
--   home_mode(hl)
-- end)

local work_mode = require("custom.work")
hl.bind(main_mod .. " + W", function()
  work_mode(hl)
end)

-- NVR cameras (password comes from the keyring; URL is fed through a pipe so it stays out of mpv's argv/ps)
-- CPU decoding and wlshm: with a game open the GPU runs out of VRAM and the window stays black
local function nvr_view(channel)
  return hl.dsp.exec_cmd(
    "zsh -c 'mpv --profile=low-latency --hwdec=no --vo=wlshm --rtsp-transport=tcp --title=camera-"
      .. channel
      .. ' --playlist=<(printf "rtsp://admin:%s@nvr.home:554/ch'
      .. channel
      .. '/main/av_stream\\n" "$(secret-tool lookup service nvr user admin)")'
      .. "'"
  )
end
hl.bind(main_mod .. " + ALT + F1", nvr_view(1))
hl.bind(main_mod .. " + ALT + F2", nvr_view(2))
hl.bind(main_mod .. " + ALT + F3", nvr_view(3))

-- Portable monitor: workspaces 21-25 on mainMod + ALT + [1-5]
require("portable")(hl, main_mod, move_to)

-- For Noctalia Color templates
require("noctalia").apply_theme()
