--!nonstrict
-- Bar widget: one cloud. Red when something needs you, details on hover.

local model = require("./model.luau")
local view = require("./view.luau")

local COLOR = { ok = "on_surface", busy = "primary", off = "on_surface_variant", error = "error" }
local last = nil

local function render(text)
	last = text
	local v = view.decode(text)
	local glyph, sentence, level = view.overall(v)
	barWidget.setGlyph(glyph)
	barWidget.setGlyphColor(COLOR[level])
	barWidget.setVisible(level == "error" or noctalia.getConfig("only_problems") ~= true)
	if #v.items == 0 then
		barWidget.setTooltip(sentence)
		return
	end
	local rows = {}
	for _, it in ipairs(v.items) do
		table.insert(rows, { it.name, view.describe(it) })
	end
	barWidget.setTooltip(rows)
end

noctalia.state.watch(model.KEY_VIEW, render)
render(noctalia.state.get(model.KEY_VIEW))
noctalia.setUpdateInterval(60000)

-- Keeps "5 min ago" honest.
function update()
	render(last)
end

function onConfigChanged()
	render(last)
end

function onClick()
	noctalia.togglePanel(model.ID .. ":panel")
end
