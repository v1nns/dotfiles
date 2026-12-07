--!nonstrict
-- Draws the tabs the tracker service publishes; clicking a tab focuses that window.

local function focus(address)
  noctalia.runAsync({ "hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:' .. address .. '" })' })
end

local function render(tabs)
  local rows = {}
  for _, tab in tabs or {} do
    table.insert(rows, ui.row({
      key = tab.address,
      paddingH = 10,
      paddingV = 6,
      radius = 6,
      fill = tab.active and "primary" or "surface_container_high",
      onClick = function()
        focus(tab.address)
      end,
    }, {
      ui.label({
        text = tab.title,
        maxLines = 1,
        maxWidth = 168,
        color = tab.active and "on_primary" or "on_surface",
        fontWeight = tab.active and "bold" or "normal",
      }),
    }))
  end
  layer.render(ui.column({ fill = "surface", padding = 6, gap = 4, flexGrow = 1 }, rows))
end

noctalia.state.watch("tabs", render)
render(noctalia.state.get("tabs"))
