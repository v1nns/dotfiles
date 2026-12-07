--!nonstrict
-- Draws the tabs the tracker service publishes; clicking a tab focuses that window.

local function focus(address)
  noctalia.runAsync({ "hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:' .. address .. '" })' })
end

local function render(tabs)
  local rows = {}
  for _, tab in tabs or {} do
    local children = {}
    local icon = noctalia.appIconPath(tab.class, 16)
    if icon then
      table.insert(children, ui.image({ path = icon, width = 16, height = 16 }))
    end
    table.insert(children, ui.label({
      text = tab.title,
      fontSize = 13,
      maxLines = 1,
      maxWidth = 144,
      color = tab.active and "on_primary" or "on_surface",
      fontWeight = tab.active and "bold" or "normal",
    }))
    table.insert(rows, ui.row({
      key = tab.address,
      paddingH = 10,
      paddingV = 6,
      gap = 8,
      align = "center",
      radius = 6,
      fill = tab.active and "primary" or "surface_container_high",
      tooltip = tab.fullTitle,
      onClick = function()
        focus(tab.address)
      end,
    }, children))
  end
  layer.render(ui.row({ fill = "surface", gap = 2, flexGrow = 1 }, {
    ui.box({ width = 4 }),
    ui.column({ paddingV = 6, gap = 4, flexGrow = 1 }, rows),
    ui.box({ width = 1, fill = "outline_variant" }),
  }))
end

noctalia.state.watch("tabs", render)
render(noctalia.state.get("tabs"))
