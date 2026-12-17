#!/bin/sh
set -eu
[ "$(uname -s)" = Darwin ] || { echo "Use a Mac with MX Control already running." >&2; exit 1; }
seconds="${1:-60}"
case "$seconds" in ''|*[!0-9]*) echo "Duration must be 10–600 seconds." >&2; exit 1;; esac
[ "$seconds" -ge 10 ] && [ "$seconds" -le 600 ] || { echo "Duration must be 10–600 seconds." >&2; exit 1; }
pid=$(/usr/bin/pgrep -x MXControl || :)
case "$pid" in ''|*[!0-9]*) echo "Expected exactly one running MXControl process." >&2; exit 1;; esac
started=$(/bin/ps -p "$pid" -o lstart=)
[ -n "$started" ] || { echo "MX Control exited before sampling." >&2; exit 1; }
echo "PID CPU_TIME RSS_KiB %CPU_SAMPLE"
echo "Start:"
/bin/ps -p "$pid" -o pid= -o time= -o rss= -o %cpu=
sleep "$seconds"
if [ "$(/bin/ps -p "$pid" -o lstart=)" != "$started" ]; then
    echo "The process was closed or restarted; rerun the comparison." >&2
    exit 1
fi
echo "After $seconds seconds:"
/bin/ps -p "$pid" -o pid= -o time= -o rss= -o %cpu=
