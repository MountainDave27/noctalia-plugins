#!/bin/sh
# schedule.sh TIMER [CALENDAR...]: makes a systemd user timer run at other
# times, through a file of our own next to it. The timer itself stays as it is.
# Without CALENDAR our file goes away and the original times are back.
timer=$1
shift
dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$timer.d"
file="$dir/cloud-drives.conf"

apply() {
	systemctl --user daemon-reload && systemctl --user try-restart -- "$timer"
}

for when in "$@"; do
	systemd-analyze calendar "$when" >/dev/null || exit 1
done
rm -f "$file.old"
if [ -e "$file" ]; then
	mv "$file" "$file.old" || exit 1
fi
if [ $# -gt 0 ]; then
	mkdir -p "$dir" || exit 1
	{
		echo "# Written by the Cloud Drives plugin for Noctalia. Delete it to get the original times back."
		echo "[Timer]"
		echo "OnCalendar="
		printf 'OnCalendar=%s\n' "$@"
	} >"$file" || exit 1
fi
if apply; then
	rm -f "$file.old"
	rmdir "$dir" 2>/dev/null
	exit 0
fi
# systemd refused: put back what was there.
rm -f "$file"
if [ -e "$file.old" ]; then
	mv "$file.old" "$file"
fi
apply
rmdir "$dir" 2>/dev/null
exit 1
