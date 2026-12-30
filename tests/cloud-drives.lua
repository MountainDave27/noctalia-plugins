-- Run from the repository root: luajit tests/cloud-drives.lua
local m = dofile("cloud-drives/model.luau")
local n, bad = 0, 0
local function eq(got, want, what)
	n = n + 1
	if got ~= want then
		bad = bad + 1
		print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
	end
end

local function block(t)
	local base = { Id = "x.service", LoadState = "loaded", Type = "notify", ActiveState = "active", SubState = "running", Result = "success", Description = "", NRestarts = "0", UnitFileState = "enabled", TriggeredBy = "", ExecStart = "" }
	for k, v in pairs(t) do base[k] = v end
	local out = {}
	for k, v in pairs(base) do out[#out + 1] = k .. "=" .. v end
	return table.concat(out, "\n")
end
local function exec(argv)
	local path = argv:match("^%S+")
	return "{ path=" .. path .. " ; argv[]=" .. argv .. " ; ignore_errors=no ; start_time=[n/a] ; pid=0 ; status=0/0 }"
end

local GD = exec("/usr/bin/rclone mount Google Drive: /home/a/Cloud/Google Drive --vfs-cache-mode full --volname Google Drive")
local BI = exec("/usr/bin/rclone bisync Dropbox: /home/a/Dropbox --conflict-resolve newer")
local MOUNTS = table.concat({
	"/dev/sda1 / ext4 rw 0 0",
	"Google\\040Drive: /home/a/Cloud/Google\\040Drive fuse.rclone rw 0 0",
	"Mega: /home/a/Cloud/Mega fuse.rclone rw 0 0",
}, "\n")
local mounts = m.parseMounts(MOUNTS)

-- Parsing
eq(#mounts, 2, "only rclone mounts")
eq(mounts[1], "/home/a/Cloud/Google Drive", "escaped space in a mount path")
local units = m.parseShow(block({ Id = "a.service", ExecStart = GD }) .. "\n\n" .. block({ Id = "b.service" }) .. "\n")
eq(#units, 2, "two blocks")
eq(units[1].Id, "a.service", "id of the first block")
eq(#m.parseShow(""), 0, "empty output")
local multi = m.parseShow("Id=a.service\nExecStart=" .. exec("/bin/sleep 5") .. "\nExecStart=" .. BI)[1]
eq(m.kind(multi), "job", "second ExecStart is seen too")

-- What a unit is
local function unit(t) return m.parseShow(block(t))[1] end
local gd = unit({ Id = "gd.service", ExecStart = GD, Description = "Cloud Google Drive (rclone)" })
local bi = unit({ Id = "db.service", ExecStart = BI, Type = "oneshot", UnitFileState = "static", TriggeredBy = "db.timer" })
eq(m.kind(gd), "drive", "mount is a drive")
eq(m.kind(bi), "job", "bisync is a job")
eq(m.kind(unit({ Type = "oneshot" })), "job", "oneshot is a job")
eq(m.kind(unit({ TriggeredBy = "x.timer" })), "job", "timer unit is a job")
eq(m.kind(unit({})), "service", "anything else is a service")
eq(m.kind(unit({ ExecStart = exec("/usr/bin/rclone --config /etc/r.conf mount sync: /mnt/x") })), "drive", "flags before the verb")
eq(m.kind(unit({ ExecStart = exec("/usr/bin/rclone rcd --rc-web-gui") })), "service", "rclone daemon")
eq(m.kind(unit({ ExecStart = exec("/usr/bin/notrclone mount a: /b") })), "service", "other program")
eq(m.name(gd), "Google Drive", "name from the remote")
eq(m.name(bi), "Dropbox", "name of a job")
eq(m.name(unit({ ExecStart = exec("/usr/bin/rclone sync /home/a/Docs box:Backup --fast-list") })), "box", "remote as the target")
eq(m.name(unit({ Id = "my.service", Description = "My thing" })), "My thing", "description")
eq(m.name(unit({ Id = "my.service", Description = "" })), "my", "unit id")

-- What is picked up on its own
eq(m.auto(gd), true, "enabled mount")
eq(m.auto(bi), true, "job with a timer")
eq(m.auto(unit({ ExecStart = GD, UnitFileState = "disabled", ActiveState = "inactive" })), false, "disabled leftover")
eq(m.auto(unit({ ExecStart = GD, UnitFileState = "disabled" })), true, "disabled but running")
eq(m.auto(unit({})), false, "not rclone")

-- Unit names that may reach systemctl
eq(m.validUnit("rclone-gdrive.service"), true, "plain")
eq(m.validUnit("app-gnome\\x2dkey@autostart.service"), true, "escaped")
eq(m.validUnit("-H evil.service"), false, "option")
eq(m.validUnit("a b.service"), false, "space")
eq(m.validUnit("a.timer"), false, "not a service")
eq(m.validUnit("x@.service"), false, "template")
eq(m.validUnit(nil), false, "nil")

-- rclone@gdrive.service has no file of its own, only rclone@.service has.
local ids = m.units(
	{ { unit_file = "rclone@.service" }, { unit_file = "a.service" }, { unit_file = "app-x@autostart.service" } },
	{
		{ unit = "rclone@gdrive.service", load = "loaded" },
		{ unit = "app-x@autostart.service", load = "loaded" },
		{ unit = "gone@old.service", load = "not-found" },
		{ unit = "-H evil@x.service", load = "loaded" },
		{ unit = "a.service", load = "loaded" },
	}
)
eq(table.concat(ids, " "), "a.service app-x@autostart.service rclone@gdrive.service", "instances of a template are found, once")
eq(table.concat(m.units({ { unit_file = "a.service" } }, nil), " "), "a.service", "no list of running units")

-- Mount folder
eq(m.folder(gd, mounts), "/home/a/Cloud/Google Drive", "folder with a space")
eq(m.folder(unit({ ExecStart = exec("/usr/bin/rclone mount Mega: /home/a/Cloud/Mega2") }), mounts), nil, "prefix is not a match")

-- Status
local function st(t, tm) local s = m.status(unit(t), mounts, tm); return s.level .. "/" .. s.code end
eq(st({ ExecStart = GD }), "ok/connected", "drive up")
eq(st({ ExecStart = exec("/usr/bin/rclone mount Box: /mnt/box") }), "error/not_mounted", "running without a mount")
eq(st({ ExecStart = GD, ActiveState = "activating", SubState = "start" }), "busy/connecting", "first try")
eq(st({ ExecStart = GD, ActiveState = "activating", SubState = "auto-restart", NRestarts = "3" }), "error/retrying", "waiting to retry")
eq(st({ ExecStart = GD, ActiveState = "activating", SubState = "start", NRestarts = "3" }), "error/retrying", "retrying")
eq(st({ ExecStart = GD, ActiveState = "failed", SubState = "failed", Result = "exit-code" }), "error/failed", "drive failed")
eq(st({ ExecStart = GD, ActiveState = "inactive", SubState = "dead" }), "off/disconnected", "drive stopped")
eq(st({ LoadState = "not-found", ActiveState = "inactive" }), "error/missing", "unit is gone")
local J = { ExecStart = BI, Type = "oneshot", ActiveState = "inactive", SubState = "dead" }
local function job(t) local r = {}; for k, v in pairs(J) do r[k] = v end; for k, v in pairs(t) do r[k] = v end; return r end
eq(st(job({ ExecMainExitTimestamp = "@1000" })), "ok/done", "job done")
eq(st(job({})), "off/not_run", "job without a run")
eq(st(job({ ActiveState = "activating", SubState = "start", ExecMainStartTimestamp = "@900" })), "busy/syncing", "job running")
eq(st(job({ ActiveState = "activating", SubState = "auto-restart", Result = "exit-code" })), "error/job_retrying", "job will retry")
eq(st(job({ ActiveState = "failed", SubState = "failed", Result = "exit-code", ExecMainExitTimestamp = "@1000" })), "error/job_failed", "job failed")
eq(st({}), "ok/running", "service up")
eq(st({ ActiveState = "inactive", SubState = "dead" }), "off/stopped", "service stopped")
local s = m.status(unit(job({ ExecMainExitTimestamp = "@1000" })), mounts, { next = 5000, last = 900 })
eq(s.at, 1000, "time of the last run"); eq(s.next, 5000, "time of the next run")
eq(m.status(unit(job({})), mounts, { last = 900 }).at, 900, "timer remembers runs before a reboot")

-- Notifications: one per problem
local function item(level, code, kind) return { { unit = "a", kind = kind or "drive", level = level, code = code or level, at = 1 } } end
local mem = {}
eq(#m.events(mem, item("ok"), 0), 0, "fine")
eq(#m.events(mem, item("error"), 10), 0, "short drop stays quiet")
eq(#m.events(mem, item("ok"), 30), 0, "and so does its end")
eq(#m.events(mem, item("error"), 100), 0, "drop starts")
local e = m.events(mem, item("error"), 100 + m.GRACE)
eq(#e, 1, "long drop is reported"); eq(e[1] and e[1].what, "down", "as down")
eq(#m.events(mem, item("error"), 900), 0, "only once")
eq(#m.events(mem, item("busy"), 910), 0, "reconnecting is not recovery")
e = m.events(mem, item("ok"), 920)
eq(e[1] and e[1].what, "up", "recovery")
eq(#m.events(mem, item("ok"), 930), 0, "recovery once")
mem = {}
eq(#m.events(mem, item("error", "job_failed", "job"), 0), 0, "old failure at start")
eq(#m.events(mem, item("error", "job_failed", "job"), 500), 0, "stays quiet")
eq(#m.events(mem, item("busy", "syncing", "job"), 510), 0, "new run")
eq(#m.events(mem, item("error", "job_failed", "job"), 520), 1, "new failure at once")
eq(#m.events(mem, item("error", "job_failed", "job"), 580), 0, "once")
eq(#m.events(mem, item("ok", "done", "job"), 600), 0, "job success is silent")
mem = {}; m.events(mem, item("ok", "done", "job"), 0)
eq(#m.events(mem, item("error", "job_retrying", "job"), 10), 0, "retry is not a failure yet")
eq(#m.events(mem, item("error", "job_failed", "job"), 20), 1, "final failure")

-- Space
local df = m.parseDf("   1B-blocks   Used   Avail\n 10737418240 10618314752 119103488\n")
eq(df and df.free, 119103488, "free space"); eq(df and df.size, 10737418240, "size")
eq(m.parseDf("1B-blocks Used Avail\n1125899906842624 0 1125899906842624\n"), nil, "cloud without a limit")
eq(m.parseDf("1B-blocks Used Avail\n 0 0 0\n"), nil, "no size"); eq(m.parseDf(""), nil, "no output")
local _, remotes = m.parseMounts(MOUNTS)
eq(remotes["/home/a/Cloud/Google Drive"], "Google Drive:", "remote behind a folder")
eq(m.about({ total = 100, used = 60, free = 30 }).free, 30, "the cloud's own number")
eq(m.about({ total = 100, used = 60 }).free, 40, "free worked out"); eq(m.about({ used = 60 }), nil, "no limit, nothing to show"); eq(m.about(nil), nil, "no answer")
eq(m.isFull({ size = 10737418240, free = 119103488 }), true, "nearly full")
eq(m.isFull({ size = 2 * 1024 ^ 4, free = 50 * 1024 ^ 3 }), false, "2 % of a lot is a lot")
eq(m.isFull({ size = 10737418240, free = 1073741824 }), false, "10 % left")
local f = m.parseFolder("T\t30\t3\nD\t20\t2\tA & b\nF\t10\t1\tc.txt\nR\t5\t7\n")
eq(f.bytes, 30, "folder total"); eq(#f.rows, 2, "rows"); eq(f.rows[1].name, "A & b", "name with spaces")
eq(f.rows[1].dir, true, "folder"); eq(f.rows[2].dir, false, "file"); eq(f.restCount, 7, "the rest")
local rem = m.parseRemotes("Google Drive:        drive   \nFilen.io:            filen\ngp: google photos\n")
eq(rem["Google Drive"], "drive", "type of a remote"); eq(rem["Filen.io"], "filen", "without padding"); eq(rem.gp, "google photos", "type with a space")
eq(m.remote(gd), "Google Drive", "remote of a drive"); eq(m.remote(unit({ Description = "x" })), nil, "no remote")
for t, l in pairs(m.LOGOS) do
	local fh = l.file and io.open("cloud-drives/logos/" .. l.file .. ".svg")
	eq(fh ~= nil or l.glyph ~= nil, true, "logo file for " .. t)
	if fh then fh:close() end
end
-- Logos
eq(table.concat(m.slugs("Home Assistant"), " "), "homeassistant home", "whole name, then the first word")
eq(table.concat(m.slugs("Filen.io"), " "), "filendotio", "dot"); eq(#m.slugs("Š"), 0, "nothing usable"); eq(#m.slugs(nil), 0, "no name")
local svg, color = m.logo('<svg fill="#0082C9" role="img" viewBox="0 0 24 24"><title>N</title><script>x</script><path d="M1 2l-3.5,4z"/></svg>')
eq(color, "#0082C9", "brand colour"); eq(svg:find("script") == nil and svg:find('d="M1 2l%-3.5,4z"') ~= nil, true, "only the outline is kept")
eq(m.logo('<svg fill="#FFFC00" role="img"><path d="M1 2z"/></svg>'):find("#111111") ~= nil, true, "dark on a light colour")
eq(m.logo("<html>404</html>"), nil, "not an icon"); eq(m.logo(nil), nil, "nothing")
eq(m.picture("/a/b.JPEG"), "jpg", "picture"); eq(m.picture("/a/b.txt"), nil, "not a picture")

-- Schedules
local function times(s) local t = m.parseTimes(s); return t and table.concat(t, " ") end
eq(times("20.15, 8 14:30"), "08:00 14:30 20:15", "times in any style")
eq(times("8, 8:00"), "08:00", "the same time once")
for _, s in ipairs({ "", "25", "8:75", "banana", "8:00; rm -rf", "-1", "8:5" }) do eq(times(s), nil, "no time: " .. s) end
eq(m.calendar({ every = 180 })[1], "*-*-* 00/3:00:00", "every three hours")
eq(m.calendar({ every = 7 }), nil, "not offered"); eq(m.calendar({ times = "x" }), nil, "nonsense")
eq(table.concat(m.calendar({ times = "20, 8:30" }), "|"), "*-*-* 08:30:00|*-*-* 20:00:00", "two times")
local function timer(...) local o = "DropInPaths=\n"; for _, c in ipairs({ ... }) do o = o .. "TimersCalendar={ OnCalendar=" .. c .. " ; next_elapse=Tue 2026-12-29 20:00:00 -05 }\n" end return m.parseTimer(o) end
eq(timer("*-*-* 14,20:00:00").times, "14:00, 20:00", "hours in one line")
eq(timer("*-*-* 20:00:00", "*-*-* 08:30:00").times, "08:30, 20:00", "times on two lines")
eq(timer("Mon *-*-* 10:00:00").other, "Mon *-*-* 10:00:00", "weekdays stay as they are")
eq(timer("*-*-* 08:00:00", "Mon *-*-* 10:00:00").times, nil, "a mix is not simplified")
for _, e in ipairs(m.EVERY) do eq(timer(m.calendar({ every = e })[1]).every, e, "there and back: " .. e) end
eq(m.parseTimer("TimersMonotonic={ OnUnitActiveUSec=1h ; next_elapse=5 }\nTimersMonotonic={ OnBootUSec=5min ; next_elapse=0 }").every, 60, "every hour since the last run")
eq(m.parseTimer("TimersMonotonic={ OnUnitActiveUSec=2h ; next_elapse=5 }").other, "2h", "another span")
eq(m.parseTimer("DropInPaths=/h/.config/systemd/user/a.timer.d/cloud-drives.conf").changed, true, "changed by us")
eq(m.validTimer("dropbox-sync.timer"), true, "timer"); eq(m.validTimer("../x.timer"), false, "no paths"); eq(m.validTimer("a.service"), false, "not a timer"); eq(m.validTimer("-x.timer"), false, "not an option")
for _, bad in ipairs({ "a;b.timer", "$(x).timer", "a b.timer", "a/b.timer", "a\nb.timer", "`x`.timer" }) do eq(m.validTimer(bad), false, "refused: " .. bad); eq(m.validUnit((bad:gsub("timer$", "service"))), false, "refused service: " .. bad) end
eq(m.waiting({ a = { since = 1 } }), true, "down, not said yet"); eq(m.waiting({ a = { since = 1, told = true }, b = {} }), false, "nothing to wait for")
eq(m.key("a\\x2d/b@1.service"), "a_x2d_b_1", "safe key")
eq(m.bytes(119103488), "114 MB", "MB"); eq(m.bytes(10737418240), "10 GB", "GB")
eq(m.bytes(1610612736), "1.5 GB", "one decimal"); eq(m.bytes(0), "0 B", "zero")

-- rclone GUI
eq(m.guiUrl("x\nINFO: GUI available at http://127.0.0.1:1/login?a=1\nINFO: GUI available at http://127.0.0.1:2/login?a=2\n"), "http://127.0.0.1:2/login?a=2", "newest address")
eq(m.guiUrl("GUI available at http://evil.example/127.0.0.1:1/"), nil, "other computer")
eq(m.guiUrl("GUI available at http://127.0.0.1:80@evil.example/"), nil, "address in disguise")
eq(m.guiUrl(""), nil, "no address")

-- Shortcut
eq(m.bindLine("niri", "noctalia msg x"), 'Mod+Shift+C repeat=false { spawn "noctalia" "msg" "x"; }', "niri bind")
eq(m.bindLine("kde", "x"), nil, "unknown compositor")
eq(m.bindLine("umbriel", "noctalia msg x"), '"Mod+Shift+C" = { action = "spawn noctalia msg x", repeat = false }', "umbriel bind")
eq(m.bindLine("hyprland", "noctalia msg x"), "bind = SUPER SHIFT, C, exec, noctalia msg x", "hyprland.conf bind")
eq(m.bindLine("hyprland", "noctalia msg x", true), 'hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("noctalia msg x"))', "hyprland.lua bind")

-- Noctalia cuts the last line ending off what a command printed.
eq(m.parseRemotes("gdrive: drive").gdrive, "drive", "the only remote")
eq(m.parseRemotes("a:   mega\ngoogle photos: google photos")["google photos"], "google photos", "the last remote")
eq(m.parseRemotes("a: mega\r\nb: drive\r\n").a, "mega", "line endings")

eq(m.fitsBeside("Dropbox", "dropbox-sync"), true, "short name, service beside it")
eq(m.fitsBeside("Synchronise the CAD drawings folder", "cad-sync"), false, "long name")
eq(m.fitsBeside("CAD", "synchronise-the-cad-drawings-folder"), false, "long service")

-- Relative time
local function ago(s) local k, c = m.ago(s); return k .. ":" .. tostring(c) end
eq(ago(-5), "now:0", "clock moved"); eq(ago(59), "now:0", "seconds")
eq(ago(60), "minutes:1", "minute"); eq(ago(3599), "minutes:59", "59 min")
eq(ago(3600), "hours:1", "hour"); eq(ago(86400), "days:1", "day")

-- Summary
eq(m.summary({}).code, "empty", "nothing watched")
eq(m.summary({ { level = "ok" }, { level = "busy" }, { level = "error" } }).code, "error", "problem first")
eq(m.summary({ { level = "ok" }, { level = "busy" } }).code, "busy", "then activity")
eq(m.summary({ { level = "ok" }, { level = "off" } }).code, "off", "then stopped ones")
eq(m.summary({ { level = "ok" } }).code, "ok", "all good")

print(("%d checks, %d failed"):format(n, bad))
os.exit(bad == 0 and 0 or 1)
