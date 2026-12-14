#!/bin/sh
# One venue's day, as root, stopping at the first step that fails:
#
#   /root/Securities/bin/day.sh XNSE
#
# MIC is one of XNAS XCME XCBO XNSE XBOM XIMC. Root's cron runs it once per venue
# (deploy/RUNBOOK.md, Scheduling). install.sh puts it in bin/ with the program.
set -eu
[ $# -eq 1 ] || { echo "usage: /root/Securities/bin/day.sh MIC" >&2; exit 2; }
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini download  --venue "$1"
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini normalize --venue "$1" --reason "daily $1"
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini load      --venue "$1"
