--!nonstrict
-- The panel. Three pages: what is going on, choosing what to watch, and what
-- takes up space on a drive.
-- It only draws and asks; service.luau does the work.

local model = require("./model.luau")
local view = require("./view.luau")
local tr = noctalia.tr

local v = { ready = false, items = {} }
local page = "status" -- or "choose" or "space"
local confirm = nil -- unit waiting for a second click
local details = nil -- unit whose log is open
local log = nil -- its last lines, nil while loading
local timing = nil -- { unit, timer, now, pick, bad }: the schedule being changed
local catalog = nil
local query = ""
local copied = false
local editing, draft, brand = nil, "", "" -- unit being renamed, what its boxes say
local visit = 0 -- makes the inputs fresh on each visit; they keep their text otherwise
local nonce, ticks = 0, 0
local closeButton = true
local corners = 1 -- the shell's corner radius scale
local accent, compact, cards, showSpace, logos = "primary", false, true, true, true -- settings
local home = noctalia.expandPath("~")
-- Page "space"
local drive, path = nil, "" -- item being looked at, folder inside it ("" or "a/b/")
local listed, listedAt = nil, nil -- see model.parseFolder; when the drive was listed
local scan = nil -- { count } while listing, { failed = "why" } after a failure
local render

local GLYPH = { drive = "cloud", job = "refresh", service = "server-2" }
local function tintOf(level)
	return level == "error" and "error" or level == "off" and "on_surface_variant" or accent
end
local SECTIONS = { "problem", "drive", "job", "service" }

local function ask(op, unit, value)
	nonce = nonce + 1
	noctalia.state.set(model.KEY_REQUEST, noctalia.json.encode({ n = nonce, op = op, unit = unit, value = value }))
end

-- State watchers run under a tight time budget, so the drawing is done from
-- an ordinary callback right after.
local function later(fn)
	if not noctalia.readFileAsync("plugin.toml", fn) then
		fn()
	end
end

local function openChoose()
	page, query, catalog, editing = "choose", "", nil, nil
	visit, copied = visit + 1, false
	ask("catalog")
	render()
end

-- ── Building blocks ─────────────────────────────────────────────────────────

local function text(s, size, color, extra)
	local p = { text = s, fontSize = size, color = color }
	for k, x in pairs(extra or {}) do
		p[k] = x
	end
	return ui.label(p)
end

-- Controls are reused by position, and one without a glyph would keep the glyph
-- of the button that was there before. A key of its own prevents that.
local function button(p)
	p.key = p.key or ((p.text or "") .. ":" .. (p.glyph or ""))
	return ui.button(p)
end

local function iconButton(glyph, tip, onClick, enabled)
	return button({ glyph = glyph, variant = "ghost", controlSize = "sm", tooltip = tip, enabled = enabled ~= false, onClick = onClick })
end

local function badge(glyph, tint, size)
	return ui.column({ width = size, height = size, radius = 10 * corners, fill = tint .. "/0.14", align = "center", justify = "center" }, {
		ui.glyph({ name = glyph, size = size * 0.55, color = tint }),
	})
end

-- The service's own logo, or the plain badge when there is none.
local function tile(it, glyph, tint, size)
	if logos and it.logo and not it.logo.color then
		return ui.image({ path = it.logo.path, width = size, height = size, radius = 10 * corners, fit = "cover", opacity = it.level == "off" and 0.45 or 1 })
	end
	local logo = logos and (it.logo or model.LOGOS[it.type or ""])
	if not logo then
		return badge(glyph, tint, size)
	end
	local inner = math.floor(size * 0.56)
	return ui.column({
		width = size, height = size, radius = 10 * corners, fill = logo.color, border = "on_surface/0.18", borderWidth = 1,
		align = "center", justify = "center", opacity = it.level == "off" and 0.45 or 1,
	}, {
		not logo.glyph and ui.image({ path = logo.path or ("logos/" .. logo.file .. ".svg"), width = inner, height = inner, fit = "contain" })
			or ui.glyph({ name = logo.glyph, size = inner, color = "#FFFFFF" }),
	})
end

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

local function emptyState(glyph, title, body, button)
	local children = {
		badge(glyph, accent, 56),
		text(title, 15, "on_surface", { fontWeight = "semibold", textAlign = "center" }),
		text(body, 13, "on_surface_variant", { textAlign = "center", maxWidth = 320, maxLines = 4 }),
	}
	if button then
		table.insert(children, button)
	end
	return ui.column({ gap = 12, paddingV = 28, align = "center" }, children)
end

-- ── Page: status ────────────────────────────────────────────────────────────

local function showDetails(it)
	if details == it.unit then
		details = nil
		return render()
	end
	details, log = it.unit, nil
	render()
	-- What the program itself said; systemd's own lines only when it said nothing.
	local function read(match, fallback)
		noctalia.runAsync({ "journalctl", "--user", match .. it.unit, "--lines=6", "--output=cat", "--quiet", "--no-pager" }, function(r)
			if details ~= it.unit then
				return
			end
			local lines = noctalia.string.trim(r.stdout)
			if lines == "" and fallback then
				return read(fallback)
			end
			log = lines
			render()
		end)
	end
	read("_SYSTEMD_USER_UNIT=", "--unit=")
end

local openSpace -- below

-- ── Changing when a sync runs ───────────────────────────────────────────────

local function openTiming(it)
	if timing and timing.unit == it.unit then
		timing = nil
		return render()
	end
	local mine = { unit = it.unit, timer = it.timer }
	timing, confirm, details = mine, nil, nil
	visit = visit + 1
	noctalia.runAsync({ "systemctl", "--user", "show", "-p", "TimersCalendar,TimersMonotonic,DropInPaths", "--", it.timer }, function(r)
		if timing == mine then
			mine.now = model.parseTimer(r.stdout)
			mine.pick = { every = mine.now.every, times = mine.now.times }
			render()
		end
	end)
end

local function saveTiming()
	if not model.calendar(timing.pick) then
		timing.bad = true
		return render()
	end
	ask("schedule", timing.unit, { timer = timing.timer, pick = timing.pick })
	timing = nil
	render()
end

local function timingBox()
	local t = timing
	if not t.now then
		return text(tr("summary.loading"), 12, "on_surface_variant")
	end
	local options, selected = {}, nil
	for i, min in ipairs(model.EVERY) do
		options[i] = tr("every." .. min)
		if t.pick.every == min then
			selected = i
		end
	end
	table.insert(options, tr("every.times"))
	if t.pick.times then
		selected = #options
	end
	local out = {
		ui.row({ gap = 10, align = "center" }, {
			text(tr("schedule.title"), 12, "on_surface", { fontWeight = "medium" }),
			ui.select({ key = "every" .. visit, options = options, selectedIndex = selected and selected - 1 or nil, placeholder = t.now.other, controlSize = "sm", flexGrow = 1, onChange = function(_, chosen)
				t.bad = false
				t.pick = { times = t.now.times or "" }
				for i, min in ipairs(model.EVERY) do
					if options[i] == chosen then
						t.pick = { every = min }
					end
				end
				render()
			end }),
		}),
	}
	if t.pick.times then
		table.insert(out, ui.input({ key = "times" .. visit, value = t.pick.times, placeholder = "8:00, 20:00", controlSize = "sm", onChange = function(s)
			t.pick = { times = s }
			if t.bad then
				t.bad = false
				render()
			end
		end, onSubmit = saveTiming }))
	end
	table.insert(out, text(tr(t.bad and "schedule.bad" or "schedule.body"), 11, t.bad and "error" or "on_surface_variant", { maxLines = 3 }))
	local buttons = {}
	if t.now.changed then
		table.insert(buttons, button({ text = tr("action.original"), variant = "ghost", controlSize = "sm", onClick = function()
			ask("schedule", t.unit, { timer = t.timer })
			timing = nil
			render()
		end }))
	end
	table.insert(buttons, ui.spacer({ flexGrow = 1 }))
	table.insert(buttons, button({ text = tr("action.cancel"), variant = "ghost", controlSize = "sm", onClick = function()
		timing = nil
		render()
	end }))
	table.insert(buttons, button({ text = tr("action.save"), variant = "primary", controlSize = "sm", onClick = saveTiming }))
	table.insert(out, ui.row({ gap = 8, align = "center" }, buttons))
	return ui.column({ fill = "surface/0.6", radius = 8 * corners, padding = 10, gap = 10, align = "stretch" }, out)
end

local function actions(it)
	local out = {}
	if it.remote and it.level == "ok" then
		table.insert(out, iconButton("chart-pie", tr("action.space"), function()
			openSpace(it)
		end))
	end
	if it.folder and it.level == "ok" then
		table.insert(out, iconButton("folder-open", tr("action.open"), function()
			noctalia.openPath(it.folder)
			panel.close()
		end))
	end
	if it.code == "missing" then
		table.insert(out, button({ text = tr("action.remove"), variant = "outline", controlSize = "sm", onClick = function()
			ask("watch", it.unit, false)
		end }))
		return out
	end
	if it.level == "error" then
		table.insert(out, iconButton("file-text", tr("action.details"), function()
			showDetails(it)
		end))
	end
	if it.timer and it.kind == "job" then
		table.insert(out, iconButton("clock", tr("action.schedule"), function()
			openTiming(it)
		end))
	end
	if it.kind == "job" then
		if it.level == "error" then
			table.insert(out, button({ text = tr("action.retry"), variant = "primary", controlSize = "sm", onClick = function()
				ask("start", it.unit)
			end }))
		else
			local busy = it.level == "busy"
			table.insert(out, iconButton("player-play", tr(busy and "action.running" or "action.sync"), function()
				ask("start", it.unit)
			end, not busy))
		end
	elseif it.level == "error" or it.level == "off" then
		table.insert(out, button({ text = tr(it.kind == "drive" and "action.connect" or "action.start"), variant = "primary", controlSize = "sm", onClick = function()
			ask("restart", it.unit)
		end }))
	elseif it.level == "ok" then
		table.insert(out, iconButton("reload", tr(it.kind == "drive" and "action.reconnect" or "action.restart"), function()
			confirm = confirm ~= it.unit and it.unit or nil
			render()
		end))
	end
	return out
end

local function where(it)
	local s = view.describe(it)
	if it.folder and it.level == "ok" and not it.problem then
		local path = it.folder
		if path:sub(1, #home + 1) == home .. "/" then
			path = "~" .. path:sub(#home + 1)
		end
		s = s .. " · " .. path
	end
	return s
end

local function row(it)
	local tint = tintOf(it.level)
	local bad = it.level == "error" or it.problem ~= nil
	local glyph = GLYPH[it.kind]
	if it.kind == "drive" then
		glyph = bad and "cloud-x" or it.level == "off" and "cloud-off" or "cloud"
	elseif bad then
		glyph = "alert-circle"
	end
	local title = text(it.name, 14, "on_surface", { fontWeight = "semibold", maxLines = 1 })
	local under = nil
	if it.kind ~= "drive" then
		-- Who does the work: the systemd service behind the name.
		local unit = it.unit:gsub("%.service$", "")
		local label = text(unit, 11, "on_surface_variant/0.8", { maxLines = 1, flexGrow = 1 })
		if model.fitsBeside(it.name, unit) then
			title = ui.row({ gap = 8, align = "center" }, { title, label })
		else
			under = label
		end
	end
	local about = {
			title,
			text(where(it), 12, bad and "error" or it.level == "busy" and accent or "on_surface_variant", { maxLines = 2 }),
	}
	if under then
		table.insert(about, 2, under)
	end
	if it.kind ~= "drive" and not compact and it.note and it.note ~= "" and it.note ~= it.name then
		table.insert(about, text(it.note, 11, "on_surface_variant/0.8", { maxLines = 1 }))
	end
	if it.space and showSpace and it.level == "ok" then
		local used = math.min(1, math.max(0, 1 - it.space.free / it.space.size))
		local full = model.isFull(it.space)
		table.insert(about, ui.row({ gap = 8, align = "center" }, {
			ui.progress({ progress = used, height = 4, flexGrow = 1, radius = 2, fill = full and "error" or accent, track = "on_surface/0.12" }),
			text(tr("space", { free = model.bytes(it.space.free), size = model.bytes(it.space.size) }), 11, full and "error" or "on_surface_variant", { maxLines = 1 }),
		}))
	end
	local line = {
		tile(it, glyph, bad and "error" or tint, compact and 28 or 36),
		ui.column({ gap = compact and 0 or 2, flexGrow = 1 }, about),
	}
	for _, b in ipairs(actions(it)) do
		table.insert(line, b)
	end
	local children = { ui.row({ gap = 12, align = "center" }, line) }

	if confirm == it.unit and it.level == "ok" then
		table.insert(children, ui.row({ gap = 8, align = "center" }, {
			text(tr(it.kind == "drive" and "confirm.drive" or "confirm.service"), 12, "on_surface", { flexGrow = 1, maxLines = 3 }),
			button({ text = tr("action.cancel"), variant = "ghost", controlSize = "sm", onClick = function()
				confirm = nil
				render()
			end }),
			button({ text = tr(it.kind == "drive" and "action.reconnect" or "action.restart"), variant = "primary", controlSize = "sm", onClick = function()
				confirm = nil
				ask("restart", it.unit)
				render()
			end }),
		}))
	end
	if timing and timing.unit == it.unit then
		table.insert(children, timingBox())
	end
	if details == it.unit and it.level == "error" then
		local shown = log == nil and tr("details.loading") or log == "" and tr("details.empty") or log
		table.insert(children, ui.column({ fill = "surface/0.6", radius = 8 * corners, padding = 10 }, {
			text(shown, 11, "on_surface_variant", { maxLines = 12 }),
		}))
	end
	return ui.column({ key = it.unit, gap = 10, paddingH = cards and 12 or 4, paddingV = compact and 5 or 10, align = "stretch" }, children)
end

-- The way to everything this panel doesn't do: rclone's own GUI.
local function guiRow()
	if not v.gui then
		local note = v.gui_problem and tr("gui." .. v.gui_problem) or tr("gui.body")
		return card({ ui.row({ gap = 10, paddingH = cards and 12 or 4, paddingV = compact and 5 or 10, align = "center" }, {
			ui.column({ gap = 2, flexGrow = 1 }, {
				text(tr("gui.title"), 14, "on_surface", { fontWeight = "medium" }),
				text(note, 11, v.gui_problem and "error" or "on_surface_variant", { maxLines = 2 }),
			}),
			button({ text = tr("action.open_gui"), glyph = "external-link", variant = "outline", controlSize = "sm", onClick = function()
				ask("gui")
			end }),
		}) })
	end
	return card({ ui.row({ gap = 8, paddingH = cards and 12 or 4, paddingV = compact and 5 or 10, align = "center" }, {
		ui.column({ gap = 2, flexGrow = 1 }, {
			text(tr("gui.running"), 14, "on_surface", { fontWeight = "medium" }),
			text(tr("gui.running_body"), 11, "on_surface_variant", { maxLines = 3 }),
		}),
		button({ text = tr("action.open_gui"), variant = "ghost", controlSize = "sm", onClick = function()
			ask("gui")
		end }),
		button({ text = tr("action.stop"), variant = "outline", controlSize = "sm", onClick = function()
			ask("gui_stop")
		end }),
	}) })
end

local function statusPage()
	if not v.ready then
		return { emptyState("cloud", tr("summary.loading"), "") }
	elseif v.broken then
		return { emptyState("cloud-x", tr("summary.broken"), tr("broken.body")) }
	elseif #v.items == 0 then
		return { emptyState("cloud", tr("empty.title"), tr("empty.body"), button({
			text = tr("empty.button"), glyph = "plus", variant = "primary", onClick = function()
				openChoose()
			end,
		})) }
	end
	local out = {}
	for _, section in ipairs(SECTIONS) do
		local rows = {}
		for _, it in ipairs(v.items) do
			-- Whatever is broken comes first, so it is never below the fold.
			local place = (it.level == "error" or it.problem) and "problem" or it.kind
			if place == section then
				table.insert(rows, row(it))
			end
		end
		if #rows > 0 then
			table.insert(out, ui.column({ gap = 8, align = "stretch" }, {
				text(tr("section." .. section), 12, "on_surface_variant", { fontWeight = "semibold" }),
				card(rows),
			}))
		end
	end
	table.insert(out, guiRow())
	return out
end

-- ── Page: space ─────────────────────────────────────────────────────────────

-- rclone lists the whole drive once into a file in the plugin's data folder,
-- after that every folder is just a sum over it. Listing runs as a unit of its
-- own: it may take minutes and must not depend on the panel being open.

local function listFile(it)
	local dir = noctalia.pluginDataDir()
	return dir and (dir .. "/space/" .. model.key(it.unit) .. ".tsv")
end

local function scanUnit(it)
	return "cloud-drives-scan-" .. model.key(it.unit) .. ".service"
end

local function script(name)
	return noctalia.pluginDir() .. "/" .. name
end

local function readFolder()
	local it, at = drive, path
	noctalia.runAsync({ "sh", script("folder.sh"), listFile(it), at }, function(r)
		if drive ~= it or path ~= at then
			return
		end
		listed = model.parseFolder(r.stdout)
		render()
	end, 30000)
end

local function startScan()
	local it = drive
	scan, listed = { count = 0 }, nil
	render()
	noctalia.runAsync({ "systemd-run", "--user", "--collect", "--quiet", "--nice=10", "--unit=" .. scanUnit(it), "sh", script("scan.sh"), it.remote, listFile(it) }, function(r)
		if drive == it and r.exitCode ~= 0 then
			scan = { failed = noctalia.string.trim(r.stderr) }
			render()
		end
	end)
end

local function stopScan()
	local part = listFile(drive) .. ".part"
	noctalia.runAsync({ "systemctl", "--user", "stop", scanUnit(drive) }, function()
		noctalia.removeFile(part)
	end, 15000)
	page, scan = "status", nil
	render()
end

-- Is the listing still going? Called every other second while it is on screen.
local function checkScan()
	local it = drive
	noctalia.runAsync({ "sh", "-c", 'systemctl --user is-active --quiet "$1"; echo $?; wc -l 2>/dev/null <"$2.part"', "sh", scanUnit(it), listFile(it) }, function(r)
		if drive ~= it or not scan or scan.failed then
			return
		end
		local state, count = r.stdout:match("^(%d+)%s*(%d*)")
		if state == "0" then
			scan.count = tonumber(count) or scan.count
			return render()
		end
		local file = listFile(it)
		local info = noctalia.fileInfo(file)
		if noctalia.fileExists(file .. ".err") or not info then
			local why = noctalia.string.trim(noctalia.readFile(file .. ".err") or "")
			scan = { failed = why:match("([^\n]*)$") }
			return render()
		end
		scan, listedAt = nil, info.mtime
		readFolder()
	end)
end

openSpace = function(it)
	page, drive, path, listed, listedAt, scan, confirm, details = "space", it, "", nil, nil, nil, nil, nil
	local file = listFile(it)
	noctalia.runAsync({ "systemctl", "--user", "is-active", "--quiet", scanUnit(it) }, function(r)
		if drive ~= it then
			return
		end
		local info = noctalia.fileInfo(file)
		if r.exitCode == 0 then
			scan = { count = 0 }
			render()
		elseif info and noctalia.nowMs() / 1000 - info.mtime < 86400 then
			listedAt = info.mtime
			readFolder()
		else
			startScan()
		end
	end)
	render()
end

local function goTo(to)
	path, listed = to, nil
	readFolder()
end

local function spaceRow(e, biggest)
	local share = biggest > 0 and e.bytes / biggest or 0
	return ui.row({
		key = path .. e.name,
		gap = 12,
		paddingH = cards and 12 or 4,
		paddingV = compact and 4 or 8,
		align = "center",
		onClick = e.dir and function()
			goTo(path .. e.name .. "/")
		end or nil,
	}, {
		ui.glyph({ name = e.dir and "folder" or "file", size = 18, color = e.dir and accent or "on_surface_variant" }),
		ui.column({ gap = 5, flexGrow = 1 }, {
			ui.row({ gap = 8, align = "center" }, {
				text(e.name, 13, "on_surface", { flexGrow = 1, maxLines = 1 }),
				text(model.bytes(e.bytes), 12, "on_surface", { fontWeight = "medium" }),
			}),
			ui.progress({ progress = share, height = 4, radius = 2, fill = accent, track = "on_surface/0.12" }),
		}),
		ui.glyph({ name = "chevron-right", size = 16, color = "on_surface_variant", opacity = e.dir and 1 or 0 }),
	})
end

local function spacePage()
	if scan and scan.failed then
		return { emptyState("cloud-x", tr("space.failed"), scan.failed ~= "" and scan.failed or tr("details.empty"), button({
			text = tr("action.retry"), variant = "primary", onClick = startScan,
		})) }
	elseif scan then
		return { emptyState("chart-pie", tr("space.scanning"), scan.count > 0 and noctalia.trp("space.scanned", scan.count) or tr("space.scanning_body"), button({
			text = tr("action.cancel"), variant = "outline", onClick = stopScan,
		})) }
	elseif not listed then
		return { text(tr("summary.loading"), 13, "on_surface_variant") }
	end
	local out, rows = {}, {}
	-- What the cloud counts and the list doesn't have. Worth a word only when it is a lot.
	local extra = path == "" and drive.space and drive.space.used - listed.bytes or 0
	if extra > math.max(200 * 1024 ^ 2, listed.bytes * 0.05) then
		table.insert(out, text(tr("space.extra", { size = model.bytes(extra) }), 12, "on_surface_variant", { maxLines = 4 }))
	end
	local biggest = listed.rows[1] and listed.rows[1].bytes or 0
	for _, e in ipairs(listed.rows) do
		table.insert(rows, spaceRow(e, biggest))
	end
	if #rows == 0 then
		table.insert(out, text(tr("space.empty"), 13, "on_surface_variant"))
	else
		table.insert(out, card(rows))
	end
	if listed.restCount then
		table.insert(out, text(noctalia.trp("space.rest", listed.restCount, { size = model.bytes(listed.restBytes) }), 12, "on_surface_variant"))
	end
	table.insert(out, ui.row({ gap = 8, align = "center" }, {
		text(tr("space.checked", { ago = view.ago(listedAt) }), 12, "on_surface_variant", { flexGrow = 1 }),
		button({ text = tr("action.recount"), glyph = "refresh", variant = "ghost", controlSize = "sm", onClick = function()
			path = ""
			startScan()
		end }),
	}))
	return out
end

local function spaceHeader()
	local where = path == "" and drive.name or path:match("([^/]+)/$")
	local under = listed and noctalia.trp("space.total", listed.files, { size = model.bytes(listed.bytes) }) or tr("action.space")
	return {
		iconButton("arrow-left", tr("action.back"), function()
			if path == "" or scan then
				page = "status"
				render()
			else
				goTo(path:match("^(.*/)[^/]+/$") or "")
			end
		end),
		ui.column({ gap = 2, flexGrow = 1 }, {
			text(where, 16, "on_surface", { fontWeight = "bold", maxLines = 1 }),
			text(under, 12, "on_surface_variant", { maxLines = 1 }),
		}),
		iconButton("folder-open", tr("action.open"), function()
			noctalia.openPath(drive.folder .. "/" .. path)
			panel.close()
		end),
	}
end

-- ── Page: choose ────────────────────────────────────────────────────────────

local function saveName()
	if editing then
		ask("rename", editing, draft)
		editing = nil
		render()
	end
end

local function edit(c)
	editing, draft, brand = c.unit, c.name, ""
	visit = visit + 1
end

-- Name and picture of one service.
local function editBox(c)
	local function find()
		ask("logo", c.unit, brand ~= "" and brand or draft)
	end
	local note = c.logo_note
	local out = {
		ui.row({ gap = 10, align = "center" }, {
			tile({ logo = c.logo, type = c.brand }, GLYPH[c.kind], accent, 32),
			ui.input({ key = "rename" .. visit .. c.unit, focus = true, value = c.name, flexGrow = 1, controlSize = "sm", onChange = function(s)
				draft = s
			end, onSubmit = saveName }),
			iconButton("check", tr("action.save"), saveName),
		}),
	}
	if logos then
		local line = {
			ui.input({ key = "logo" .. visit .. c.unit, placeholder = tr("logo.hint"), flexGrow = 1, controlSize = "sm", onChange = function(s)
				brand = s
			end, onSubmit = find }),
			button({ text = tr("logo.find"), variant = "outline", controlSize = "sm", enabled = note ~= "busy", onClick = find }),
			iconButton("photo", tr("logo.pick"), function()
				ask("logo_pick", c.unit)
			end),
		}
		if c.logo then
			table.insert(line, iconButton("trash", tr("logo.remove"), function()
				ask("logo_remove", c.unit)
			end))
		end
		table.insert(out, ui.row({ gap = 6, align = "center" }, line))
		table.insert(out, text(tr("logo." .. (note or "body")), 11, note and note ~= "busy" and "error" or "on_surface_variant", { maxLines = 3 }))
	end
	return ui.column({ key = c.unit, gap = 8, paddingH = 12, paddingV = 10, align = "stretch" }, out)
end

local function chooseRow(c)
	if editing == c.unit then
		return editBox(c)
	end
	local line = {
		ui.column({ gap = 2, flexGrow = 1 }, {
			text(c.name, 14, "on_surface", { fontWeight = "medium", maxLines = 1 }),
			text(c.unit, 11, "on_surface_variant", { maxLines = 1 }),
		}),
	}
	if c.on then
		table.insert(line, iconButton("pencil", tr("action.rename"), function()
			edit(c)
			render()
		end))
	end
	table.insert(line, ui.toggle({ checked = c.on, onChange = function(s)
		c.on = s == "true"
		ask("watch", c.unit, c.on)
		-- Something new without a logo: offer a name and a picture right away.
		if c.on and logos and not c.logo and not model.LOGOS[c.brand or ""] then
			edit(c)
		end
		render()
	end }))
	return ui.row({ key = c.unit, gap = 10, paddingH = 12, paddingV = 8, align = "center" }, line)
end

-- Shortcuts belong to the compositor, so we hand over a line ready to paste.
local function shortcutCard()
	local command = "noctalia msg panel-toggle " .. model.ID .. ":panel"
	local config = noctalia.getenv("XDG_CONFIG_HOME")
	if not config or config == "" then
		config = (noctalia.getenv("HOME") or "") .. "/.config"
	end
	local bind = model.bindLine(noctalia.compositor.name(), command, noctalia.fileExists(config .. "/hypr/hyprland.lua"))
	return card({ ui.row({ gap = 10, paddingH = 12, paddingV = 10, align = "center" }, {
		ui.column({ gap = 2, flexGrow = 1 }, {
			text(tr("shortcut.title"), 14, "on_surface", { fontWeight = "medium" }),
			text(tr(copied and "shortcut.copied" or bind and "shortcut.body" or "shortcut.command"), 11, copied and accent or "on_surface_variant", { maxLines = 3 }),
		}),
		button({ text = tr("action.copy"), glyph = copied and "check" or "copy", variant = "outline", controlSize = "sm", onClick = function()
			copied = noctalia.copyToClipboard(bind or command, "text/plain")
			render()
		end }),
	}) })
end

local function choosePage()
	local out = {
		text(tr("choose.body"), 13, "on_surface_variant", { maxLines = 3 }),
		ui.input({ key = "search" .. visit, value = query, placeholder = tr("choose.search"), onChange = function(s)
			query = s
			render()
		end }),
	}
	if not catalog then
		table.insert(out, text(tr("summary.loading"), 13, "on_surface_variant"))
		return out
	end
	local rows, hidden = {}, 0
	local q = noctalia.string.trim(query):lower()
	for _, c in ipairs(catalog) do
		local match
		if q == "" then
			match = c.on or c.own
		else
			match = (c.name .. " " .. c.unit):lower():find(q, 1, true) ~= nil
		end
		if match and #rows < 40 then
			table.insert(rows, chooseRow(c))
		else
			hidden = hidden + 1
		end
	end
	if #rows > 0 then
		table.insert(out, card(rows))
	end
	if q == "" and hidden > 0 then
		table.insert(out, text(noctalia.trp("choose.more", hidden), 12, "on_surface_variant", { maxLines = 2 }))
	elseif #rows == 0 then
		table.insert(out, text(tr("choose.nothing"), 13, "on_surface_variant", { maxLines = 2 }))
	end
	if q == "" then
		table.insert(out, shortcutCard())
	end
	return out
end

-- ── Frame ───────────────────────────────────────────────────────────────────

render = function()
	local header
	if page == "choose" then
		header = {
			iconButton("arrow-left", tr("action.back"), function()
				page, editing = "status", nil
				render()
			end),
			text(tr("choose.title"), 16, "on_surface", { fontWeight = "bold", flexGrow = 1 }),
		}
	elseif page == "space" then
		header = spaceHeader()
	else
		local glyph, sentence, level = view.overall(v)
		header = {
			badge(glyph, tintOf(level), 40),
			ui.column({ gap = 2, flexGrow = 1 }, {
				text(tr("name"), 16, "on_surface", { fontWeight = "bold" }),
				text(sentence, 12, level == "error" and "error" or "on_surface_variant", { maxLines = 1 }),
			}),
			iconButton("list-check", tr("action.choose"), openChoose),
			iconButton("settings", tr("action.settings"), function()
				panel.close()
				noctalia.openSettings()
			end),
		}
	end
	if closeButton then
		table.insert(header, iconButton("x", tr("action.close"), function()
			panel.close()
		end))
	end
	local choosing = page ~= "status"
	-- Lists keep their height, or things would jump while typing and clicking.
	panel.render(ui.column({ gap = 16, align = "stretch", minHeight = choosing and 620 or nil }, {
		-- 4 px: the same inset ui.scroll gives the cards below.
		ui.row({ gap = choosing and 4 or 12, paddingH = choosing and 0 or 4, align = "center" }, header),
		ui.scroll({ key = page .. path, flexGrow = 1, gap = 16, align = "stretch" }, page == "choose" and choosePage() or page == "space" and spacePage() or statusPage()),
	}))
end

noctalia.state.watch(model.KEY_VIEW, function(value)
	later(function()
		v = view.decode(value)
		if page == "status" then
			render()
		end
	end)
end)

noctalia.state.watch(model.KEY_CATALOG, function(value)
	later(function()
		local list = noctalia.json.decode(value or "")
		catalog = type(list) == "table" and list or {}
		if page == "choose" then
			render()
		end
	end)
end)

-- Runs once a second while open; the sentences only change by the minute.
function update()
	ticks = ticks + 1
	if page == "space" and scan and not scan.failed and ticks % 2 == 0 then
		checkScan()
	end
	if ticks % 20 == 0 and page == "status" then
		render()
	end
end

-- `panel-open mountaindave27/cloud-drives:panel choose` goes straight to the list.
function onOpen(context)
	accent = noctalia.getConfig("accent") or "primary"
	compact = noctalia.getConfig("compact") == true
	cards = noctalia.getConfig("cards") ~= false
	logos = noctalia.getConfig("logos") ~= false
	showSpace = noctalia.getConfig("show_space") ~= false
	corners = tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1
	closeButton = noctalia.getSetting("shell.show_close_buttons") ~= false
	page, confirm, details, editing, query = "status", nil, nil, nil, ""
	drive, path, scan, listed, timing = nil, "", nil, nil, nil
	v = view.decode(noctalia.state.get(model.KEY_VIEW))
	panel.setWantsSecondTicks(true)
	ask("open")
	if context == "choose" then
		openChoose()
	else
		render()
	end
end

function onClose()
	ask("close")
end
