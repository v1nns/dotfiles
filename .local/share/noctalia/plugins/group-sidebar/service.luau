--!nonstrict
-- Follows Hyprland and publishes the focused window's group as "tabs".
-- The sidebar layer is shown, on the focused window's monitor, only while that window is in a group.

local SIDEBAR = "sidebar"

-- socket2 events that can change the focused group, its order, its titles or its monitor
local REFRESH_EVENTS = {
  activewindowv2 = true,
  openwindow = true,
  closewindow = true,
  movewindowv2 = true,
  windowtitlev2 = true,
  togglegroup = true,
  moveintogroup = true,
  moveoutofgroup = true,
  focusedmon = true,
  workspacev2 = true,
  reset = true,
}

local QUERY = 'printf "[%s,%s,%s]" "$(hyprctl -j activewindow)" "$(hyprctl -j clients)" "$(hyprctl -j monitors)"'

local running = false
local pending = false
local shownOutput = nil

-- "user@host:~/projects/foo" -> "foo"; "Page — Mozilla Firefox" (class "firefox") -> "Page".
local function shortTitle(title, class)
  local path = string.match(title, "^[^%s@]+@[^%s:]+:%s*(.+)$")
  if path then
    return string.match(path, "([^/]+)/?$") or path
  end
  local classWord = string.lower(string.match(class, "^%a+") or "")
  for _, separator in ipairs({ " — ", " %- " }) do
    local page, app = string.match(title, "^(.+)" .. separator .. "(.-)$")
    if page and classWord ~= "" and string.find(string.lower(app), classWord, 1, true) then
      return page
    end
  end
  return title
end

local function hide()
  noctalia.state.set("tabs", {})
  noctalia.layer.hide(SIDEBAR)
end

local function apply(result)
  local data = result.exitCode == 0 and noctalia.json.decode(result.stdout)
  if not data then
    hide()
    return
  end
  local active, clients, monitors = data[1], data[2], data[3]
  if not active.grouped or #active.grouped == 0 then
    hide()
    return
  end

  local byAddress = {}
  for _, client in clients do
    byAddress[client.address] = client
  end
  local tabs = {}
  for _, address in active.grouped do
    local client = byAddress[address]
    if client then
      local title = client.title ~= "" and client.title or client.class
      table.insert(tabs, {
        address = address,
        title = shortTitle(title, client.class),
        fullTitle = title,
        class = client.class,
        active = address == active.address,
      })
    end
  end

  local output = nil
  for _, monitor in monitors do
    if monitor.id == active.monitor then
      output = monitor.name
    end
  end
  if output and output ~= shownOutput then
    noctalia.layer.configure(SIDEBAR, { output = output })
    shownOutput = output
  end

  noctalia.state.set("tabs", tabs)
  noctalia.layer.show(SIDEBAR)
end

-- Coalesces bursts of events into at most one query in flight plus one queued.
local function refresh()
  if running then
    pending = true
    return
  end
  running = true
  noctalia.runAsync(QUERY, function(result)
    running = false
    apply(result)
    if pending then
      pending = false
      refresh()
    end
  end)
end

if noctalia.compositor.subscribe(nil, function(event)
  if REFRESH_EVENTS[event] then
    refresh()
  end
end) == nil then
  noctalia.log(`group-sidebar: no event stream on {noctalia.compositor.name()}`)
end

refresh()
