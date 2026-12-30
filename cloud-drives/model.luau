--!nonstrict
-- Everything that can be decided without Noctalia: reading systemctl output,
-- telling drives from jobs, and turning unit state into something a person
-- understands. Kept to plain Lua so tests/cloud-drives.lua can run it.

local M = {}

M.ID = "mountaindave27/cloud-drives"
M.KEY_VIEW = "view" -- service -> everyone: what to draw
M.KEY_CATALOG = "catalog" -- service -> panel: every service that can be watched
M.KEY_REQUEST = "request" -- panel -> service
M.PROPS_FIND = "Id,Type,Description,ActiveState,UnitFileState,FragmentPath,TriggeredBy,ExecStart"
M.PROPS = "Id,LoadState,Type,ActiveState,SubState,Result,Description,NRestarts,TriggeredBy,ExecMainStartTimestamp,ExecMainExitTimestamp,ExecMainStatus,ExecStart"

M.GUI_UNIT = "cloud-drives-rclone-gui.service" -- rclone's own web GUI, started by us

-- A drive has to stay down this long (seconds) before it is worth a
-- notification. Wi-Fi coming back after sleep is not.
M.GRACE = 90

local VERBS = {
	mount = "drive",
	mount2 = "drive",
	cmount = "drive",
	nfsmount = "drive",
	bisync = "job",
	sync = "job",
	copy = "job",
	move = "job",
}

-- One pass with plain searches: Noctalia gives every callback little CPU time.
function M.parseShow(text)
	text = text or ""
	local units, cur, pos, len = {}, nil, 1, #text
	while pos <= len do
		local stop = text:find("\n", pos, true) or len + 1
		if stop == pos then
			cur = nil
		else
			local eq = text:find("=", pos, true)
			if eq and eq < stop then
				local k, v = text:sub(pos, eq - 1), text:sub(eq + 1, stop - 1)
				if not cur then
					cur = {}
					units[#units + 1] = cur
				end
				if k == "ExecStart" and cur[k] then
					cur[k] = cur[k] .. "\n" .. v
				else
					cur[k] = v
				end
			end
		end
		pos = stop + 1
	end
	return units
end

local function unescape(s)
	return (s:gsub("\\(%d%d%d)", function(o)
		return string.char(tonumber(o, 8))
	end))
end

-- Mount folders of all rclone mounts in /proc/mounts, and folder -> remote.
function M.parseMounts(text)
	local out, remotes = {}, {}
	for remote, target, fs in (text or ""):gmatch("([^\n ]+) ([^\n ]+) ([^\n ]+)[^\n]*") do
		if fs == "fuse.rclone" then
			target = unescape(target)
			out[#out + 1] = target
			remotes[target] = unescape(remote)
		end
	end
	return out, remotes
end

-- The rclone verb and everything after it, or nil.
local function rclone(unit)
	for path, argv in (unit.ExecStart or ""):gmatch("path=(%S+) ; argv%[%]=(.-) ; ignore_errors") do
		if path:match("([^/]+)$") == "rclone" then
			local rest = argv:gsub("^%S+", "")
			local pos = 1
			while true do
				local _, e, word = rest:find("%s+(%S+)", pos)
				if not e then
					break
				end
				if VERBS[word] then
					return word, rest:sub(e + 1)
				end
				pos = e + 1
			end
		end
	end
	return nil
end

function M.kind(unit)
	local verb = rclone(unit)
	if verb then
		return VERBS[verb]
	end
	if unit.Type == "oneshot" or (unit.TriggeredBy or "") ~= "" then
		return "job"
	end
	return "service"
end

-- Name of the rclone remote a unit works with, or nil.
function M.remote(unit)
	local verb, rest = rclone(unit)
	if verb then
		-- "Google Drive: /mnt/x": systemd prints arguments without quotes, so
		-- a remote with a space is only recognisable when it comes first.
		local first = rest:match("^%s*([^:/%-][^:/]*):")
		local remote = first or rest:match("%s([^:/%s]+):")
		return remote
	end
	return nil
end

function M.name(unit)
	local remote = M.remote(unit)
	if remote then
		return remote
	end
	if (unit.Description or "") ~= "" then
		return unit.Description
	end
	return ((unit.Id or ""):gsub("%.service$", ""))
end

-- Watched without asking: rclone units that are in use. A disabled leftover is not.
function M.auto(unit)
	if not rclone(unit) then
		return false
	end
	return (unit.UnitFileState or ""):match("^enabled") ~= nil
		or (unit.TriggeredBy or "") ~= ""
		or (unit.ActiveState or "inactive") ~= "inactive"
end

function M.validUnit(id)
	return type(id) == "string"
		and id:match("^[%w_:\\][%w_:%.\\@%-]*%.service$") ~= nil
		and id:match("@%.service$") == nil
end

-- Every service worth looking at. systemd lists files and loaded units apart,
-- and an instance such as rclone@gdrive.service is only among the loaded ones.
function M.units(files, loaded)
	local ids, seen = {}, {}
	local function add(id)
		if M.validUnit(id) and not seen[id] then
			seen[id] = true
			ids[#ids + 1] = id
		end
	end
	for _, f in ipairs(files) do
		add(f.unit_file)
	end
	for _, u in ipairs(loaded or {}) do
		if u.load == "loaded" then
			add(u.unit)
		end
	end
	return ids
end

function M.folder(unit, mounts)
	local best = nil
	local argv = " " .. (unit.ExecStart or "") .. " "
	for _, target in ipairs(mounts) do
		if argv:find(" " .. target .. " ", 1, true) and (not best or #target > #best) then
			best = target
		end
	end
	return best
end

-- Output of `df -B1 --output=size,used,avail`. rclone reports exactly 1 PiB
-- for clouds that don't tell how much space there is.
function M.parseDf(text)
	local size, used, avail = (text or ""):match("\n%s*(%d+)%s+(%d+)%s+(%d+)")
	size, used, avail = tonumber(size), tonumber(used), tonumber(avail)
	if not size or size <= 0 or size >= 1125899906842624 then
		return nil
	end
	return { size = size, used = used, free = avail }
end

-- Decoded `rclone about --json`. Some clouds leave parts of it out.
function M.about(v)
	if type(v) ~= "table" then
		return nil
	end
	local size, used, free = tonumber(v.total), tonumber(v.used), tonumber(v.free)
	free = free or size and used and size - used
	used = used or size and free and size - free
	if not size or size <= 0 or not free then
		return nil
	end
	return { size = size, used = used, free = math.max(0, free) }
end

-- Nearly full: under 5 % left, but never while there are still 5 GB.
function M.isFull(space)
	return space.free < space.size * 0.05 and space.free < 5 * 1024 ^ 3
end

-- Output of folder.sh.
function M.parseFolder(text)
	local out = { bytes = 0, files = 0, rows = {} }
	for line in (text or ""):gmatch("[^\n]+") do
		local t, bytes, files, name = line:match("^(%u)\t(%d+)\t(%d+)\t?(.*)$")
		bytes, files = tonumber(bytes), tonumber(files)
		if t == "T" then
			out.bytes, out.files = bytes, files
		elseif t == "R" then
			out.restBytes, out.restCount = bytes, files
		elseif t then
			out.rows[#out.rows + 1] = { dir = t == "D", bytes = bytes, files = files, name = name }
		end
	end
	return out
end

-- `rclone listremotes --long`: remote name -> type.
function M.parseRemotes(text)
	local out = {}
	for line in (text or ""):gmatch("[^\r\n]+") do
		local name, kind = line:match("^([^:]+):%s*(.-)%s*$")
		if name then
			out[name] = kind
		end
	end
	return out
end

-- rclone type -> logo on a tile in the brand's colour. Types that say nothing
-- about the company behind them (s3, webdav, crypt) have none on purpose.
M.LOGOS = {
	b2 = { file = "backblaze", color = "#E21E29" },
	box = { file = "box", color = "#0061D5" },
	drive = { file = "googledrive", color = "#4285F4" },
	dropbox = { file = "dropbox", color = "#0061FF" },
	filen = { file = "filen", color = "#000000" },
	["google photos"] = { file = "googlephotos", color = "#4285F4" },
	iclouddrive = { file = "icloud", color = "#3693F3" },
	mega = { file = "mega", color = "#D9272E" },
	onedrive = { glyph = "brand-onedrive", color = "#0078D4" },
	protondrive = { file = "protondrive", color = "#6D4AFF" },
}

-- ── Logos the user adds ─────────────────────────────────────────────────────

-- Names Simple Icons may know a brand under: the whole name, then its first word.
function M.slugs(name)
	local function slug(s)
		return (s:lower():gsub("%+", "plus"):gsub("&", "and"):gsub("%.", "dot"):gsub("[^%w]", ""))
	end
	local all, first = slug(name or ""), slug((name or ""):match("[%w%.%+]+") or "")
	local out = {}
	if all ~= "" then
		out[1] = all
	end
	if first ~= "" and first ~= all then
		out[#out + 1] = first
	end
	return out
end

-- A downloaded icon -> our own SVG with nothing but its outline in it, and the
-- brand's colour. The outline is dark when white would not show on that colour.
function M.logo(svg)
	local color = (svg or ""):match('^%s*<svg[^>]- fill="(#%x%x%x%x%x%x)"')
	local paths = {}
	for d in (svg or ""):gmatch('<path[^>]- d="([%w%s%.,%+%-]+)"') do
		paths[#paths + 1] = '<path d="' .. d .. '"/>'
	end
	if not color or #paths == 0 then
		return nil
	end
	local r, g, b = color:match("#(%x%x)(%x%x)(%x%x)")
	local light = 0.299 * tonumber(r, 16) + 0.587 * tonumber(g, 16) + 0.114 * tonumber(b, 16) > 175
	return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="' .. (light and "#111111" or "#ffffff") .. '">' .. table.concat(paths) .. "</svg>", color
end

-- Extension of a picture we can show, or nil.
function M.picture(path)
	local ext = (path or ""):lower():match("%.(%w+)$")
	return ({ svg = "svg", png = "png", jpg = "jpg", jpeg = "jpg", webp = "webp" })[ext or ""]
end

-- ── Schedules ───────────────────────────────────────────────────────────────

function M.validTimer(id)
	return type(id) == "string"
		and id:match("^[%w_:\\][%w_:%.\\@%-]*%.timer$") ~= nil
		and id:match("@%.timer$") == nil
end

-- What the panel offers, in minutes.
M.EVERY = { 15, 30, 60, 180, 360, 720 }
local EVERY = {
	[15] = "*-*-* *:00/15:00",
	[30] = "*-*-* *:00/30:00",
	[60] = "*-*-* *:00:00",
	[180] = "*-*-* 00/3:00:00",
	[360] = "*-*-* 00/6:00:00",
	[720] = "*-*-* 00/12:00:00",
}
local SPANS = { ["15min"] = 15, ["30min"] = 30, ["1h"] = 60, ["3h"] = 180, ["6h"] = 360, ["12h"] = 720 }

-- "8, 14:30 20.15" -> { "08:00", "14:30", "20:15" }, sorted; nil when a part is no time.
function M.parseTimes(text)
	local out, seen = {}, {}
	for word in (text or ""):gmatch("[^%s,;]+") do
		local h, min = word:match("^(%d%d?)[:%.](%d%d)$")
		if not h then
			h, min = word:match("^(%d%d?)$"), "0"
		end
		h, min = tonumber(h), tonumber(min)
		if not h or h > 23 or min > 59 then
			return nil
		end
		local t = ("%02d:%02d"):format(h, min)
		if not seen[t] then
			seen[t] = true
			out[#out + 1] = t
		end
	end
	table.sort(out)
	return #out > 0 and #out <= 24 and out or nil
end

-- What the user picked, { every = minutes } or { times = "8:00, 20:00" }, as
-- OnCalendar values. nil when it makes no sense.
function M.calendar(pick)
	if type(pick) ~= "table" then
		return nil
	elseif pick.every then
		local c = EVERY[tonumber(pick.every)]
		return c and { c } or nil
	end
	local times = M.parseTimes(tostring(pick.times or ""))
	if not times then
		return nil
	end
	local out = {}
	for _, t in ipairs(times) do
		out[#out + 1] = "*-*-* " .. t .. ":00"
	end
	return out
end

-- `systemctl show` of one timer -> { every } or { times } or { other = "as
-- systemd says it" }; changed = our file is in effect.
function M.parseTimer(text)
	text = text or ""
	local out = { changed = text:find("/cloud-drives.conf", 1, true) ~= nil }
	local specs, times = {}, {}
	for c in text:gmatch("OnCalendar=([^;\n]-) ;") do
		specs[#specs + 1] = c
		local hours, mins = c:match("^%*%-%*%-%* ([%d,]+):([%d,]+):00$")
		for h in (hours or ""):gmatch("%d+") do
			for min in mins:gmatch("%d+") do
				times[#times + 1] = h .. ":" .. min
			end
		end
		if not hours then
			times = nil
			break
		end
	end
	local span = text:match("OnUnitActiveUSec=([^;\n]-) ;") or text:match("OnUnitInactiveUSec=([^;\n]-) ;")
	if #specs == 0 then
		out.every = SPANS[span or ""]
		out.other = not out.every and (span or "?") or nil
		return out
	end
	if #specs == 1 and not span then
		for min, c in pairs(EVERY) do
			if c == specs[1] then
				out.every = min
				return out
			end
		end
	end
	local clean = times and not span and M.parseTimes(table.concat(times, " "))
	if clean then
		out.times = table.concat(clean, ", ")
	else
		out.other = table.concat(specs, ", ")
	end
	return out
end

-- Something is down but not reported yet: look again soon, however rarely the
-- user wants to be checked on otherwise.
function M.waiting(memory)
	for _, mem in pairs(memory) do
		if mem.since and not mem.told then
			return true
		end
	end
	return false
end

-- Safe in a file name and in a unit name.
function M.key(unit)
	return (unit:gsub("%.service$", ""):gsub("[^%w_%-]", "_"))
end

-- 1024-based, the way the clouds themselves count their "10 GB".
function M.bytes(n)
	local units, i = { "B", "KB", "MB", "GB", "TB" }, 1
	while n >= 1024 and i < #units do
		n, i = n / 1024, i + 1
	end
	if n >= 10 or i == 1 or n % 1 < 0.05 then
		return ("%d %s"):format(math.floor(n + 0.5), units[i])
	end
	return ("%.1f %s"):format(n, units[i])
end

-- Address of the running GUI from rclone's log: the newest one, and only on this computer.
function M.guiUrl(text)
	local url = nil
	for u in (text or ""):gmatch("GUI available at (http://%S+)") do
		url = u
	end
	if url and (url:find("^http://127%.0%.0%.1:%d+/") or url:find("^http://localhost:%d+/")) then
		return url
	end
	return nil
end

-- Whether a service's own name still fits on the line behind the name we show.
-- Counted in bytes, so wide scripts give up sooner instead of running over.
function M.fitsBeside(name, unit)
	return #name * 8 + #unit * 6 <= 230
end

-- The line to paste into the compositor's config, or nil if we don't know it.
-- lua: Hyprland 0.55 and newer can be set up in hyprland.lua instead.
function M.bindLine(compositor, command, lua)
	if compositor == "niri" then
		local words = {}
		for w in command:gmatch("%S+") do
			words[#words + 1] = '"' .. w .. '"'
		end
		return "Mod+Shift+C repeat=false { spawn " .. table.concat(words, " ") .. "; }"
	elseif compositor == "umbriel" then
		return '"Mod+Shift+C" = { action = "spawn ' .. command .. '", repeat = false }'
	elseif compositor == "hyprland" and lua then
		return 'hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("' .. command .. '"))'
	elseif compositor == "hyprland" then
		return "bind = SUPER SHIFT, C, exec, " .. command
	elseif compositor == "sway" then
		return "bindsym Mod4+Shift+c exec " .. command
	end
	return nil
end

local function stamp(v)
	return tonumber((v or ""):match("^@(%d+)"))
end

-- level: ok | busy | off | error. code: which sentence to show.
function M.status(unit, mounts, timer)
	local kind = M.kind(unit)
	local active, sub = unit.ActiveState, unit.SubState
	local s = { level = "ok", code = "running" }
	local function set(level, code)
		s.level, s.code = level, code
		return s
	end
	if kind == "drive" then
		s.folder = M.folder(unit, mounts)
	end
	if timer then
		s.next = timer.next
	end
	if unit.LoadState == "not-found" then
		return set("error", "missing")
	end

	if kind == "job" then
		s.at = stamp(unit.ExecMainExitTimestamp)
		if sub == "auto-restart" then
			return set("error", "job_retrying")
		elseif active == "failed" then
			return set("error", "job_failed")
		elseif sub ~= "exited" and active ~= "inactive" then
			s.at = stamp(unit.ExecMainStartTimestamp)
			return set("busy", "syncing")
		elseif s.at then
			return set("ok", "done")
		end
		s.at = timer and timer.last or nil
		return set("off", "not_run")
	end

	local drive = kind == "drive"
	if active == "active" then
		if drive and not s.folder then
			return set("error", "not_mounted")
		end
		return set("ok", drive and "connected" or "running")
	elseif active == "failed" then
		return set("error", "failed")
	elseif active == "inactive" then
		return set("off", drive and "disconnected" or "stopped")
	elseif active == "activating" and (sub == "auto-restart" or (tonumber(unit.NRestarts) or 0) > 0) then
		return set("error", "retrying")
	end
	return set("busy", drive and "connecting" or "starting")
end

-- Compares the new state with what was already reported. `memory` belongs to
-- the caller and is changed in place.
function M.events(memory, items, now)
	local out = {}
	for _, it in ipairs(items) do
		local mem = memory[it.unit]
		local known = mem ~= nil
		if not mem then
			mem = {}
			memory[it.unit] = mem
		end
		if it.kind == "job" then
			if it.code == "job_failed" then
				if not mem.told then
					mem.told = true
					if known then -- a failure from before we started is old news
						out[#out + 1] = { item = it, what = "job_failed" }
					end
				end
			else
				mem.told = nil
			end
		elseif it.level == "error" then
			mem.since = mem.since or now
			if not mem.told and now - mem.since >= M.GRACE then
				mem.told = true
				out[#out + 1] = { item = it, what = "down" }
			end
		elseif it.level ~= "busy" then
			if mem.told and it.level == "ok" then
				out[#out + 1] = { item = it, what = "up" }
			end
			mem.told, mem.since = nil, nil
		end
	end
	return out
end

function M.ago(seconds)
	if seconds < 60 then
		return "now", 0
	elseif seconds < 3600 then
		return "minutes", math.floor(seconds / 60)
	elseif seconds < 86400 then
		return "hours", math.floor(seconds / 3600)
	end
	return "days", math.floor(seconds / 86400)
end

function M.summary(items)
	local n = { ok = 0, busy = 0, off = 0, error = 0 }
	for _, it in ipairs(items) do
		n[it.level] = n[it.level] + 1
	end
	for _, level in ipairs({ "error", "busy", "off", "ok" }) do
		if n[level] > 0 then
			return { code = level, count = n[level] }
		end
	end
	return { code = "empty", count = 0 }
end

return M
