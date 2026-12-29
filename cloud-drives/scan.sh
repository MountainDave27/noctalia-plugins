#!/bin/sh
# scan.sh REMOTE OUT: lists every file as "size<TAB>path". Only reads.
# The list appears as OUT once it is complete; OUT.part grows meanwhile.
umask 077
mkdir -p "$(dirname "$2")" || exit 1
tab=$(printf '\t')
if rclone lsf -R --files-only --fast-list --ask-password=false --format sp --separator "$tab" -- "$1" >"$2.part" 2>"$2.err"; then
	mv -f "$2.part" "$2" && rm -f "$2.err"
else
	rm -f "$2.part"
	exit 1
fi
