--!nonstrict
-- The only entry that talks to systemd. It reads the state of the watched
-- services, publishes it for the panel, tile and bar widget, and starts or
-- restarts a service when the panel asks. It never touches files on the
-- drives, rclone's config or the units themselves. Another schedule for a timer
-- goes into a file of our own next to it, see schedule.sh.

local model = require("./model.luau")
local tr = noctalia.tr

local SLOW, FAST = 60000, 3000 -- ms between checks: unless set otherwise / panel open
local SPACE_AGE = 300 -- s before the free space is asked for again while the panel is open
local SPACE_IDLE = 3600 -- the same in the background, for the low space warning
local REDISCOVER = 3600 -- s between looking for new services; opening the list looks right away

local BATCH = 12 -- services read per step; more would exceed the CPU budget

local catalog = nil -- unit id -> { name, kind, auto, own }, from the last discovery
local choice = { watch = {}, names = {}, full = {}, logos = {} } -- what the user picked in the panel
local memory = {} -- see model.events
local actionError = {} -- unit id -> why the last click did not work
local space = {} -- unit id -> { size, used, free, at, busy }
local lastItems = {}
local guiRunning, guiProblem = false, nil
local types = {} -- remote name -> rclone type, for the logos
local lastView, lastDiscovery = nil, 0
local polling, discovering, wantCatalog = false, false, false
local panelOpen, fastUntil = false, 0

local function now()
	return math.floor(noctalia.nowMs() / 1000)
end

local function choicePath()
	local dir = noctalia.pluginDataDir()
	return dir and (dir .. "/watch.json") or nil
end

local function loadChoice()
	local path = choicePath()
	local text = path and noctalia.fileExists(path) and noctalia.readFile(path)
	local v = text and noctalia.json.decode(text)
	if type(v) == "table" then
		choice.watch = type(v.watch) == "table" and v.watch or {}
		choice.names = type(v.names) == "table" and v.names or {}
		choice.full = type(v.full) == "table" and v.full or {}
		choice.logos = type(v.logos) == "table" and v.logos or {}
	end
end

local function saveChoice()
	local path = choicePath()
	local text = noctalia.json.encode(choice)
	if path and text and noctalia.writeFile(path .. ".new", text) then
		noctalia.renameFile(path .. ".new", path)
	end
end

local function isWatched(id, unit)
	local picked = choice.watch[id]
	if picked ~= nil then
		return picked == true
	end
	return unit ~= nil and unit.auto
end

local function nameOf(id, fallback)
	return choice.names[id] or fallback
end

local logoNote = {} -- unit id -> "busy" or what went wrong, for the panel

local function logoDir()
	local dir = noctalia.pluginDataDir()
	return dir and (dir .. "/logos")
end

local function logoOf(id)
	local l = choice.logos[id]
	return type(l) == "table" and l.file and { path = logoDir() .. "/" .. l.file, color = l.color } or nil
end

local function watchedIds()
	local ids = {}
	for id, unit in pairs(catalog or {}) do
		if isWatched(id, unit) then
			table.insert(ids, id)
		end
	end
	-- Picked earlier, but the service is gone: keep it, so it does not vanish silently.
	for id, on in pairs(choice.watch) do
		if on == true and not (catalog and catalog[id]) and model.validUnit(id) then
			table.insert(ids, id)
		end
	end
	return ids
end

local function setPace()
	local fast = panelOpen or now() < fastUntil
	local slow = (tonumber(noctalia.getConfig("check_every")) or 60) * 1000
	if model.waiting(memory) then
		slow = math.min(slow, SLOW)
	end
	noctalia.setUpdateInterval(fast and FAST or slow)
end

local function publish(view)
	view.gui, view.gui_problem = guiRunning, guiProblem
	local text = noctalia.json.encode(view)
	if text and text ~= lastView then
		lastView = text
		noctalia.state.set(model.KEY_VIEW, text)
	end
end

local function publishCatalog()
	local list = {}
	for id, unit in pairs(catalog or {}) do
		table.insert(list, {
			unit = id,
			name = nameOf(id, unit.name),
			kind = unit.kind,
			on = isWatched(id, unit),
			own = unit.own,
			logo = logoOf(id),
			brand = types[unit.remote or ""],
			logo_note = logoNote[id],
		})
	end
	table.sort(list, function(a, b)
		if a.on ~= b.on then
			return a.on
		elseif a.own ~= b.own then
			return a.own
		end
		return a.name:lower() < b.name:lower()
	end)
	noctalia.state.set(model.KEY_CATALOG, noctalia.json.encode(list))
end

local function notify(events)
	if noctalia.getConfig("notifications") == false then
		return
	end
	for _, e in ipairs(events) do
		local subst = { name = e.item.name }
		local options = {
			actions = { { id = "default", label = tr("notify.show") } },
			onAction = "onNotificationClicked",
		}
		if e.what == "up" then
			noctalia.notify(tr("notify.up", subst), tr("notify.up_body"))
		elseif e.what == "job_failed" then
			noctalia.notifyError(tr("notify.job_failed", subst), tr("notify.job_failed_body"), options)
		else
			local body = e.item.kind == "drive" and "notify.down_body" or "notify.service_down_body"
			noctalia.notifyError(tr("notify.down", subst), tr(body), options)
		end
	end
end

function onNotificationClicked(_id, _context)
	noctalia.togglePanel(model.ID .. ":panel")
end

local ORDER = { drive = 1, job = 2, service = 3 }

local function build(units, timers, mounts, remotes)
	local items = {}
	for _, unit in ipairs(units) do
		if unit.Id then
			local s = model.status(unit, mounts, timers[unit.Id])
			table.insert(items, {
				unit = unit.Id,
				name = nameOf(unit.Id, model.name(unit)),
				kind = model.kind(unit),
				level = s.level,
				code = s.code,
				at = s.at,
				next = s.next,
				timer = timers[unit.Id] and timers[unit.Id].id or nil,
				folder = s.folder,
				remote = s.folder and remotes[s.folder] or nil,
				space = s.folder and space[unit.Id] and space[unit.Id].value or nil,
				note = unit.Description,
				type = types[model.remote(unit) or ""],
				logo = logoOf(unit.Id),
				problem = actionError[unit.Id],
			})
		end
	end
	table.sort(items, function(a, b)
		if a.kind ~= b.kind then
			return ORDER[a.kind] < ORDER[b.kind]
		elseif a.name:lower() ~= b.name:lower() then
			return a.name:lower() < b.name:lower()
		end
		return a.unit < b.unit
	end)
	return items
end

-- Said once per drive, and again only after there was room in between. Kept on
-- disk, or every login would repeat it.
local function warnFull(it, value)
	local full = model.isFull(value)
	if full == (choice.full[it.unit] == true) then
		return
	end
	if full and noctalia.getConfig("low_space") == false then
		return
	end
	choice.full[it.unit] = full or nil
	saveChoice()
	if full then
		noctalia.notifyError(tr("notify.full", { name = it.name }), tr("space", { free = model.bytes(value.free), size = model.bytes(value.size) }), {
			actions = { { id = "default", label = tr("notify.show") } },
			onAction = "onNotificationClicked",
		})
	end
end

-- Asks the cloud itself. The mounted folder is only the second choice: a mount
-- can go on repeating an old number (Filen's did, for as long as it ran).
local function askSpace(it, done)
	local function folder()
		return noctalia.runAsync({ "df", "-B1", "--output=size,used,avail", "--", it.folder }, function(r)
			done(r.exitCode == 0 and not r.timedOut and model.parseDf(r.stdout) or nil)
		end, 20000)
	end
	if not it.remote then
		return folder()
	end
	return noctalia.runAsync({ "rclone", "about", "--json", "--ask-password=false", "--", it.remote }, function(r)
		local value = r.exitCode == 0 and not r.timedOut and model.about(noctalia.json.decode(r.stdout))
		if value then
			done(value)
		elseif not folder() then
			done(nil)
		end
	end, 30000)
end

-- One drive at a time: every question is a whole rclone with some 75 MB of
-- memory. A slow cloud only holds up the ones after it.
local asking = false
local readSpace
function readSpace(age)
	if noctalia.getConfig("show_space") == false and noctalia.getConfig("low_space") == false then
		return
	end
	for _, it in ipairs(lastItems) do
		if asking then
			return
		end
		local known = space[it.unit] or { at = 0 }
		space[it.unit] = known
		if it.folder and it.level == "ok" and now() - known.at >= age then
			known.at = now()
			asking = askSpace(it, function(value)
				asking = false
				if value then
					known.value = value
					for _, x in ipairs(lastItems) do
						if x.unit == it.unit then
							x.space = known.value
						end
					end
					publish({ ready = true, items = lastItems })
					warnFull(it, value)
				end
				readSpace(age)
			end)
		end
	end
end

local function readTimers(text)
	local out = {}
	local list = noctalia.json.decode(text or "")
	for _, t in ipairs(type(list) == "table" and list or {}) do
		if t.activates then
			local function sec(v)
				v = tonumber(v)
				return v and v > 0 and math.floor(v / 1000000) or nil
			end
			out[t.activates] = { id = t.unit, next = sec(t.next), last = sec(t.last) }
		end
	end
	return out
end

local function poll()
	if polling or not catalog then
		return
	end
	local ids = watchedIds()
	if #ids == 0 then
		publish({ ready = true, items = {} })
		return
	end
	polling = true
	local argv = { "systemctl", "--user", "show", "--timestamp=unix", "-p", model.PROPS, "--" }
	for _, id in ipairs(ids) do
		table.insert(argv, id)
	end
	table.insert(argv, model.GUI_UNIT)
	local started = noctalia.runAsync({ "systemctl", "--user", "list-timers", "--all", "--output=json" }, function(t)
		local timers = t.exitCode == 0 and readTimers(t.stdout) or {}
		local ok = noctalia.runAsync(argv, function(r)
			polling = false
			if r.exitCode ~= 0 or r.timedOut then
				publish({ ready = true, items = {}, broken = true })
				return
			end
			local mounts, remotes = model.parseMounts(noctalia.readFile("/proc/mounts"))
			local units = model.parseShow(r.stdout)
			for i = #units, 1, -1 do
				if units[i].Id == model.GUI_UNIT then
					guiRunning = units[i].ActiveState == "active"
					table.remove(units, i)
				end
			end
			local items = build(units, timers, mounts, remotes)
			lastItems = items
			publish({ ready = true, items = items })
			readSpace(panelOpen and SPACE_AGE or SPACE_IDLE)
			notify(model.events(memory, items, now()))
			setPace()
		end)
		if not ok then
			polling = false
		end
	end)
	if not started then
		polling = false
	end
end

local function discover()
	if discovering then
		return
	end
	discovering = true
	lastDiscovery = now()
	-- Prints names and types only, never credentials.
	noctalia.runAsync({ "rclone", "listremotes", "--long", "--ask-password=false" }, function(r)
		if r.exitCode == 0 then
			types = model.parseRemotes(r.stdout)
			-- The list may be drawn already, without logos.
			if catalog and not discovering then
				publishCatalog()
				poll()
			end
		end
	end)
	local function failed()
		discovering = false
		if not catalog then
			publish({ ready = true, items = {}, broken = true })
		end
	end
	local ok = noctalia.runAsync({ "systemctl", "--user", "list-unit-files", "--type=service", "--output=json" }, function(r)
		local list = r.exitCode == 0 and noctalia.json.decode(r.stdout)
		if type(list) ~= "table" then
			return failed()
		end
		local ids = {}
		local found = {}
		local function step(from)
			if from > #ids then
				discovering = false
				catalog = found
				if wantCatalog then
					wantCatalog = false
					publishCatalog()
				end
				poll()
				return
			end
			local argv = { "systemctl", "--user", "show", "-p", model.PROPS_FIND, "--" }
			for i = from, math.min(from + BATCH - 1, #ids) do
				table.insert(argv, ids[i])
			end
			local started = noctalia.runAsync(argv, function(s)
				if s.exitCode ~= 0 or s.timedOut then
					return failed()
				end
				for _, unit in ipairs(model.parseShow(s.stdout)) do
					if model.validUnit(unit.Id) then
						found[unit.Id] = {
							name = model.name(unit),
							remote = model.remote(unit),
							kind = model.kind(unit),
							auto = model.auto(unit),
							own = (unit.FragmentPath or ""):find("/.config/systemd/user/", 1, true) ~= nil,
						}
					end
				end
				step(from + BATCH)
			end)
			if not started then
				failed()
			end
		end
		local asked = noctalia.runAsync({ "systemctl", "--user", "list-units", "--all", "--type=service", "--output=json" }, function(u)
			local loaded = u.exitCode == 0 and noctalia.json.decode(u.stdout)
			ids = model.units(list, type(loaded) == "table" and loaded or nil)
			step(1)
		end)
		if not asked then
			failed()
		end
	end)
	if not ok then
		failed()
	end
end

-- verb: "start" or "restart". The unit's start limit is cleared first:
-- a person clicking the button is not a crash loop.
local function act(verb, id)
	actionError[id] = nil
	fastUntil = now() + 60
	setPace()
	noctalia.runAsync({ "systemctl", "--user", "reset-failed", "--", id }, function()
		noctalia.runAsync({ "systemctl", "--user", verb, "--no-block", "--", id }, function(r)
			if r.exitCode ~= 0 then
				actionError[id] = noctalia.string.trim(r.stderr):match("^[^\n]*")
			end
			poll()
		end)
	end)
end

-- file: name in our logo folder, nil to go back to the usual icon.
local function setLogo(id, file, color)
	local old = choice.logos[id]
	choice.logos[id] = file and { file = file, color = color } or nil
	logoNote[id] = nil
	saveChoice()
	if type(old) == "table" and old.file and old.file ~= file then
		noctalia.removeFile(logoDir() .. "/" .. old.file)
	end
	publishCatalog()
	poll()
end

local function logoFailed(id, why)
	logoNote[id] = why
	publishCatalog()
end

-- A new name each time, or the old picture would stay in the shell's cache.
local function logoName(id, ext)
	noctalia.mkdirAll(logoDir())
	return model.key(id) .. "-" .. now() .. "." .. ext
end

-- Asks Simple Icons for one brand by name, and only after a click.
local function findLogo(id, name)
	local slugs = model.slugs(name)
	local function try(i)
		if not slugs[i] then
			return logoFailed(id, "none")
		end
		local ok = noctalia.http({ url = "https://cdn.simpleicons.org/" .. slugs[i] }, function(r)
			local svg, color = model.logo(r.ok and r.status == 200 and #r.body < 200000 and r.body or nil)
			if svg then
				local file = logoName(id, "svg")
				if noctalia.writeFile(logoDir() .. "/" .. file, svg) then
					return setLogo(id, file, color)
				end
				return logoFailed(id, "failed")
			elseif r.status == 404 then
				return try(i + 1)
			end
			logoFailed(id, "offline")
		end)
		if not ok then
			logoFailed(id, "offline")
		end
	end
	logoNote[id] = "busy"
	publishCatalog()
	try(1)
end

local function copyLogo(id, path)
	path = noctalia.expandPath(path)
	local ext, info = model.picture(path), noctalia.fileInfo(path)
	if not ext or not info or info.isDir or info.size > 5000000 then
		return logoFailed(id, "file")
	end
	local file = logoName(id, ext)
	noctalia.runAsync({ "cp", "--", path, logoDir() .. "/" .. file }, function(r)
		if r.exitCode == 0 then
			setLogo(id, file)
		else
			logoFailed(id, "file")
		end
	end)
end

-- The dialog is a window of its own and the panel closes under it, so the
-- panel is opened again afterwards.
local function pickLogo(id)
	noctalia.runAsync({ "sh", "-c", [[
		if command -v zenity >/dev/null; then
			exec zenity --file-selection --file-filter='*.svg *.png *.jpg *.jpeg *.webp'
		elif command -v kdialog >/dev/null; then
			exec kdialog --getopenfilename "$HOME" '*.svg *.png *.jpg *.jpeg *.webp'
		fi
		exit 127]] }, function(r)
		if r.exitCode == 127 then
			return logoFailed(id, "dialog")
		elseif r.exitCode == 0 then
			copyLogo(id, (r.stdout:gsub("\n$", "")))
		end
		noctalia.runAsync({ "noctalia", "msg", "panel-open", model.ID .. ":panel", "choose" })
	end, 600000)
end

-- pick: see model.calendar; nil brings the original times back.
local function reschedule(id, timer, pick)
	local when = pick and model.calendar(pick) or {}
	if not model.validTimer(timer) or (pick and #when == 0) then
		return
	end
	actionError[id] = nil
	noctalia.runAsync({ "sh", noctalia.pluginDir() .. "/schedule.sh", timer, table.unpack(when) }, function(r)
		if r.exitCode ~= 0 then
			actionError[id] = noctalia.string.trim(r.stderr):match("^[^\n]*")
		end
		poll()
	end, 20000)
end

-- rclone brings its own web GUI. It runs as a transient unit, so there is only
-- ever one, it can be stopped from the panel and it is gone after a logout.
local function openGui()
	guiProblem = nil
	fastUntil = now() + 60
	setPace()
	noctalia.runAsync({ "systemctl", "--user", "is-active", "--quiet", model.GUI_UNIT }, function(running)
		if running.exitCode == 0 then
			noctalia.runAsync({ "journalctl", "--user", "--unit=" .. model.GUI_UNIT, "--boot", "--lines=50", "--output=cat", "--quiet", "--no-pager" }, function(r)
				local url = model.guiUrl(r.stdout)
				if url then
					noctalia.runAsync({ "xdg-open", url })
				end
			end)
			return
		end
		noctalia.runAsync({ "rclone", "gui", "--help" }, function(known)
			if known.exitCode ~= 0 then
				guiProblem = "old"
				publish({ ready = true, items = lastItems })
				return
			end
			noctalia.runAsync({ "systemd-run", "--user", "--collect", "--quiet", "--unit=" .. model.GUI_UNIT, "rclone", "gui" }, function(r)
				guiProblem = r.exitCode ~= 0 and "failed" or nil
				poll()
			end)
		end)
	end)
end

noctalia.state.watch(model.KEY_REQUEST, function(text)
	local r = noctalia.json.decode(text or "")
	if type(r) ~= "table" then
		return
	end
	if r.op == "open" then
		panelOpen = true
		fastUntil = now() + 600
		setPace()
		poll()
	elseif r.op == "close" then
		panelOpen = false
		setPace()
	elseif r.op == "gui" then
		openGui()
	elseif r.op == "gui_stop" then
		noctalia.runAsync({ "systemctl", "--user", "stop", model.GUI_UNIT }, function()
			poll()
		end, 15000)
	elseif r.op == "catalog" then
		wantCatalog = true
		discover()
	elseif model.validUnit(r.unit) then
		if r.op == "start" or r.op == "restart" then
			act(r.op, r.unit)
		elseif r.op == "logo" then
			local text = noctalia.string.trim(tostring(r.value or ""))
			if text:find("^[~/]") then
				copyLogo(r.unit, text)
			else
				findLogo(r.unit, text)
			end
		elseif r.op == "logo_pick" then
			pickLogo(r.unit)
		elseif r.op == "logo_remove" then
			setLogo(r.unit, nil)
		elseif r.op == "schedule" and type(r.value) == "table" then
			reschedule(r.unit, r.value.timer, r.value.pick)
		elseif r.op == "watch" then
			if r.value ~= true and not (catalog and catalog[r.unit]) then
				choice.watch[r.unit], choice.names[r.unit] = nil, nil -- the service is gone, forget it
				if choice.logos[r.unit] then
					setLogo(r.unit, nil)
				end
			else
				choice.watch[r.unit] = r.value == true
			end
			memory[r.unit] = nil
			saveChoice()
			poll()
		elseif r.op == "rename" then
			local name = noctalia.string.trim(tostring(r.value or ""))
			choice.names[r.unit] = name ~= "" and name or nil
			saveChoice()
			publishCatalog()
			poll()
		end
	end
end)

function update()
	if now() - lastDiscovery >= REDISCOVER or not catalog then
		discover()
	else
		poll()
	end
	setPace()
end

function onConfigChanged()
	setPace()
end

loadChoice()
setPace()
discover()
