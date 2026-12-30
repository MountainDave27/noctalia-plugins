--!nonstrict
-- Settings panel: switches for the touchpad options and a pointer speed
-- slider. It reads the niri config directly and sends every change to the
-- service, which is the only entry that writes (see service.luau).

local touchpad = require("./touchpad.luau")
local tr = noctalia.tr

local s = nil
local err = ""
local pending = nil -- id of the request we are waiting for
local closeButton = true

-- Rows shown in the panel, by group. `invert` shows "off" as "Touchpad enabled".
local GROUPS = {
	{
		{ key = "off", label = "panel.enabled", invert = true },
		{ key = "disabled-on-external-mouse", label = "panel.disable_with_mouse" },
		{ key = "dwt", label = "panel.dwt" },
	},
	{
		title = "panel.section_gestures",
		{ key = "tap", label = "panel.tap" },
		{ key = "natural-scroll", label = "panel.natural_scroll" },
		{ key = "middle-emulation", label = "panel.middle_emulation" },
		{ key = "left-handed", label = "panel.left_handed" },
	},
}

local BIND = 'Mod+F9 repeat=false { spawn "noctalia" "msg" "plugin" "' .. touchpad.ID .. ':service" "all" "toggle"; }'

-- The user's look: plugin settings and the shell's corner radius.
local accent, compact, cards, corners = "primary", false, true, 1
local copied = false

local render
local savedSpeed = nil -- pointer speed in the config (or last sent), percent
local sliderPct = nil -- slider value while the user changes it, percent

local function reload()
	local st, e = touchpad.read()
	s = st
	if st then
		savedSpeed = math.floor(st.speed * 100 + 0.5)
	else
		err = e or ""
	end
end

local function send(op, a, b)
	if pending then
		return false
	end
	err = ""
	pending = touchpad.request(op, a, b)
	render()
	return true
end

-- Send the slider value (whole percent, so no decimal separator is involved)
-- unless it is already what the config holds.
local function saveSpeed()
	if not s then
		return
	end
	local pct = sliderPct
	if pct == nil or pct == savedSpeed then
		sliderPct = nil
		return
	end
	if send("speed", tostring(pct)) then
		savedSpeed = pct
	end
end

-- Re-read the config outside of a watch callback (those run under a tight
-- budget): an async read calls back once the watcher has returned.
local function later(fn)
	if not noctalia.readFileAsync(touchpad.configPath(), function()
		fn()
	end) then
		fn()
	end
end

-- The service reports back when a request is done (ours or anyone's);
-- re-read the config so the panel also follows changes made elsewhere.
noctalia.state.watch(touchpad.KEY_RESULT, function(value)
	local id, e = touchpad.parseResult(value)
	if id and id == pending then
		pending = nil
		if e and e ~= "" then
			err = e
			sliderPct = nil
		end
	end
	later(function()
		reload()
		-- A slider value skipped while the request was in flight is sent now.
		if not pending and sliderPct ~= nil then
			saveSpeed()
		end
		render()
	end)
end)

noctalia.state.watch(touchpad.KEY_ENABLED, function()
	if not pending then
		later(function()
			reload()
			render()
		end)
	end
end)

local function card(rows)
	local children = {}
	for i, row in ipairs(rows) do
		if i > 1 then
			table.insert(children, ui.separator({ color = "outline/0.25", thickness = 1, spacing = 0 }))
		end
		table.insert(children, row)
	end
	return ui.column({ fill = cards and "surface_variant/0.45" or nil, radius = 12 * corners, align = "stretch" }, children)
end

local function padded(container, props, children)
	props.paddingH = cards and 12 or 4
	props.paddingV = compact and 5 or 9
	return container(props, children)
end

local function section(title, rows)
	if not title then
		return card(rows)
	end
	return ui.column({ gap = 8, align = "stretch" }, {
		ui.label({ text = tr(title), fontSize = 12, fontWeight = "semibold", color = "on_surface_variant" }),
		card(rows),
	})
end

local function switch(row, busy)
	local on = s[row.key] == true
	if row.key == "disabled-on-external-mouse" and s.suspended then
		on = true -- paused by a manual "turn on", comes back with the next "turn off"
	end
	if row.invert then
		on = not on
	end
	return padded(ui.row, { gap = 12, align = "center" }, {
		ui.label({ text = tr(row.label), fontSize = 14, flexGrow = 1 }),
		ui.toggle({
			checked = on,
			enabled = not busy,
			onChange = function(v)
				local want = v == "true"
				if row.invert then
					want = not want
				end
				send("flag", row.key, want and "on" or "off")
			end,
		}),
	})
end

local function speed()
	local pct = sliderPct or math.floor(s.speed * 100 + 0.5)
	return padded(ui.column, { gap = 8, align = "stretch" }, {
		ui.row({ align = "center", gap = 8 }, {
			ui.label({ text = tr("panel.speed", { value = pct }), fontSize = 14, flexGrow = 1 }),
			pct ~= 0 and ui.button({
				text = tr("panel.reset"),
				glyph = "restore",
				variant = "ghost",
				controlSize = "sm",
				tooltip = tr("panel.reset_tooltip"),
				onClick = function()
					sliderPct = 0
					saveSpeed()
					render()
				end,
			}) or nil,
		}),
		ui.slider({
			min = -100,
			max = 100,
			step = 5,
			value = pct,
			onChange = function(v)
				sliderPct = math.floor(tonumber(v) or 0)
				render()
				-- Covers clicks on the track and the keyboard. While a
				-- request is in flight further values are skipped;
				-- onDragEnd sends the final one.
				saveSpeed()
			end,
			onDragEnd = function(_v)
				saveSpeed()
			end,
		}),
	})
end

local function shortcutRow()
	return padded(ui.row, { gap = 12, align = "center" }, {
		ui.column({ gap = 2, flexGrow = 1 }, {
			ui.label({ text = tr("shortcut.title"), fontSize = 14 }),
			ui.label({ text = tr(copied and "shortcut.copied" or "shortcut.body"), fontSize = 11, color = copied and accent or "on_surface_variant", maxLines = 3 }),
		}),
		ui.button({
			text = tr("shortcut.copy"),
			glyph = copied and "check" or "copy",
			variant = "outline",
			controlSize = "sm",
			onClick = function()
				copied = noctalia.copyToClipboard(BIND, "text/plain")
				render()
			end,
		}),
	})
end

render = function()
	local busy = pending ~= nil
	local body = {}
	local works, state = false, "panel.loading"
	if s == nil then
		table.insert(body, ui.label({ text = err ~= "" and err or tr("panel.loading"), color = "on_surface_variant", maxLines = 8 }))
	else
		local byMouse = not s.off and not s.suspended and s["disabled-on-external-mouse"] and s.mouse
		works = not s.off and not byMouse
		state = byMouse and "panel.state_mouse" or works and "panel.state_on" or "panel.state_off"
		if err ~= "" then
			table.insert(body, ui.label({ text = err, color = "error", maxLines = 6 }))
		end
		for _, group in ipairs(GROUPS) do
			local rows = {}
			for _, row in ipairs(group) do
				table.insert(rows, switch(row, busy))
			end
			table.insert(body, section(group.title, rows))
			if not group.title and (s.suspended or byMouse) then
				table.insert(body, ui.label({
					text = tr(s.suspended and "panel.mouse_paused" or "panel.mouse_active"),
					fontSize = 12,
					color = "on_surface_variant",
					maxLines = 4,
				}))
			end
		end
		table.insert(body, section("panel.section_pointer", { speed() }))
		table.insert(body, card({ shortcutRow() }))
	end

	local tint = works and accent or "on_surface_variant"
	local header = {
		ui.column({ width = 40, height = 40, radius = 10 * corners, fill = tint .. "/0.14", align = "center", justify = "center" }, {
			ui.glyph({ name = works and "pointer" or "pointer-off", size = 22, color = tint }),
		}),
		ui.column({ gap = 2, flexGrow = 1 }, {
			ui.label({ text = tr("name"), fontSize = 16, fontWeight = "bold" }),
			ui.label({ text = tr(state), fontSize = 12, color = "on_surface_variant", maxLines = 1 }),
		}),
		ui.button({
			glyph = "settings",
			variant = "ghost",
			controlSize = "sm",
			tooltip = tr("panel.settings"),
			onClick = function()
				panel.close()
				noctalia.openSettings()
			end,
		}),
	}
	if closeButton then
		table.insert(header, ui.button({
			glyph = "x",
			variant = "ghost",
			controlSize = "sm",
			tooltip = tr("panel.close"),
			onClick = function()
				panel.close()
			end,
		}))
	end

	panel.render(ui.column({ gap = compact and 10 or 16, align = "stretch" }, {
		-- 4 px: the same inset ui.scroll gives the cards below.
		ui.row({ align = "center", gap = 12, paddingH = 4 }, header),
		ui.scroll({ flexGrow = 1, gap = compact and 10 or 16, align = "stretch" }, body),
	}))
end

function onOpen(_context)
	closeButton = noctalia.getSetting("shell.show_close_buttons") ~= false
	accent = noctalia.getConfig("accent") or "primary"
	compact = noctalia.getConfig("compact") == true
	cards = noctalia.getConfig("cards") ~= false
	corners = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1
	copied = false
	err = ""
	pending = nil
	sliderPct = nil
	reload()
	render()
end
