--!nonstrict
-- What the tile, the bar widget and the panel share: the current view and the
-- sentences that describe it.

local model = require("./model.luau")
local tr, trp = noctalia.tr, noctalia.trp

local V = {}

function V.decode(text)
	local v = noctalia.json.decode(text or "")
	if type(v) ~= "table" then
		return { ready = false, items = {} }
	end
	v.items = v.items or {}
	return v
end

local function clock(t)
	return noctalia.formatTime(noctalia.timeFormat(), t)
end

local function ago(t)
	local unit, count = model.ago(math.floor(noctalia.nowMs() / 1000) - t)
	if unit == "now" then
		return tr("time.now")
	end
	return trp("time." .. unit, count)
end

V.ago = ago

local function upcoming(t)
	local now = math.floor(noctalia.nowMs() / 1000)
	local function day(x)
		return noctalia.formatTime("%Y-%m-%d", x)
	end
	if day(t) == day(now) then
		return tr("next.today", { time = clock(t) })
	elseif day(t) == day(now + 86400) then
		return tr("next.tomorrow", { time = clock(t) })
	end
	return tr("next.later", { date = noctalia.formatTime("%-d. %-m.", t), time = clock(t) })
end

-- One sentence about one service.
function V.describe(it)
	if it.problem then
		return it.problem
	end
	local text
	if it.code == "not_run" then
		text = it.at and tr("status.last_run", { ago = ago(it.at) }) or tr("status.not_run")
	else
		text = tr("status." .. it.code, { ago = it.at and ago(it.at) or "" })
	end
	if it.next and it.level ~= "busy" then
		text = text .. " · " .. upcoming(it.next)
	end
	return text
end

-- Glyph, sentence and level for everything together.
function V.overall(view)
	if not view.ready then
		return "cloud", tr("summary.loading"), "off"
	elseif view.broken then
		return "cloud-x", tr("summary.broken"), "error"
	end
	local s = model.summary(view.items)
	local glyph = ({ ok = "cloud-check", busy = "cloud-up", off = "cloud", error = "cloud-exclamation", empty = "cloud" })[s.code]
	local text
	if s.code == "error" or s.code == "off" then
		text = trp("summary." .. s.code, s.count)
	else
		text = tr("summary." .. s.code)
	end
	return glyph, text, s.code == "empty" and "off" or s.code
end

return V
