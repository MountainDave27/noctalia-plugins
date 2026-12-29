--!nonstrict
-- Control Center tile: lit while everything is fine, click opens the panel.
-- The label stays short, tiles cut off anything longer.

local model = require("./model.luau")
local view = require("./view.luau")

local function render(text)
	local glyph, _, level = view.overall(view.decode(text))
	shortcut.setLabel(noctalia.tr("tile"))
	shortcut.setIcon(glyph, glyph)
	shortcut.setActive(level == "ok" or level == "busy")
end

noctalia.state.watch(model.KEY_VIEW, render)
render(noctalia.state.get(model.KEY_VIEW))

function onClick()
	noctalia.togglePanel(model.ID .. ":panel")
end
