#!/bin/sh
# folder.sh LIST PREFIX: what is directly inside one folder, biggest first.
# T<TAB>bytes<TAB>files, then D or F<TAB>bytes<TAB>files<TAB>name (at most 30),
# then R<TAB>bytes<TAB>items for everything that did not fit.
export LC_ALL=C PREFIX="$2"
awk -F '\t' '
	BEGIN { p = ENVIRON["PREFIX"]; n = length(p) }
	{
		path = substr($0, length($1) + 2)
		if (n && substr(path, 1, n) != p) next
		size = $1 > 0 ? $1 : 0
		rest = substr(path, n + 1)
		i = index(rest, "/")
		key = i ? "D" substr(rest, 1, i - 1) : "F" rest
		bytes[key] += size; files[key]++; total += size; count++
	}
	END {
		printf "T\t%.0f\t%d\n", total, count
		fflush()
		for (k in bytes) printf "%s\t%.0f\t%d\t%s\n", substr(k, 1, 1), bytes[k], files[k], substr(k, 2) | "sort -t \"\t\" -k2,2nr -k4"
	}' "$1" | awk -F '\t' 'NR <= 31 { print; next } { b += $2; c++ } END { if (c) printf "R\t%.0f\t%d\n", b, c }'
