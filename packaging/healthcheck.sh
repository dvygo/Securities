#!/bin/bash
# Checks the securities install in /root/Securities, one line per check:
#
#   ok:    passed, with what was seen
#   todo:  still to do on this host, with the command
#   FAIL:  broken; healthcheck.sh exits 1
#
# install.sh runs it at the end. Run it again any time, as root:
#
#   sudo /root/Securities/healthcheck.sh
#
# It runs `securities --version` and `check-state`. check-state takes no lock and only
# rewrites its own report in state/reports/; nothing else is changed.
set -u
DIR=/root/Securities
n_ok=0 n_todo=0 n_fail=0
ok()   { echo "ok:   $*"; n_ok=$((n_ok + 1)); }
todo() { echo "todo: $*"; n_todo=$((n_todo + 1)); }
fail() { echo "FAIL: $*"; n_fail=$((n_fail + 1)); }
mode() { stat -c '%a %U' "$1" 2>/dev/null || echo missing; }

[[ $(id -u) -eq 0 ]] || { echo "run healthcheck.sh as root: sudo $DIR/healthcheck.sh" >&2; exit 1; }
[[ -x $DIR/bin/securities ]] || { echo "FAIL: no $DIR/bin/securities; run install.sh from the release folder"; exit 1; }

v=$("$DIR/bin/securities" --version 2>&1)
if [[ $v == "securities $(cat "$DIR/VERSION") ("* ]]; then ok "version: $v"; else fail "version: bin/securities --version printed: $v"; fi

l=$(ldd "$DIR/bin/securities" 2>&1 | sed 's|/bin/\.\./lib/|/lib/|')
missing=$(grep 'not found' <<<"$l" | awk '{print $1}' | tr '\n' ' ')
outside=$(grep '=> /' <<<"$l" | grep -v -F "=> $DIR/lib/" |
    grep -v -E '/(libc|libm|libdl|libpthread|librt|libresolv|libutil)\.so' | awk '{print $3}' | tr '\n' ' ')
if [[ -n $missing ]]; then fail "libraries: not found: $missing"
elif [[ -n $outside ]]; then fail "libraries: loaded from outside $DIR/lib: $outside"
else ok "libraries: $(grep -c -F "=> $DIR/lib/" <<<"$l") from $DIR/lib, the rest from glibc $(ldd --version | head -n 1 | grep -o '[0-9.]*$')"
fi

bad=""
for f in bin/securities bin/day.sh healthcheck.sh; do [[ $(mode "$DIR/$f") == "755 root" ]] || bad+=" $f is $(mode "$DIR/$f");"; done
for f in "$DIR"/lib/*; do [[ $(mode "$f") == "644 root" ]] || bad+=" lib/${f##*/} is $(mode "$f");"; done
[[ $(mode "$DIR/conf/keys.ini") == "600 root" ]] || bad+=" conf/keys.ini is $(mode "$DIR/conf/keys.ini");"
[[ -f $DIR/conf/config.ini ]] || bad+=" conf/config.ini is missing;"
if [[ -z $bad ]]; then ok "files: bin/ 0755, lib/ 0644, conf/keys.ini 0600, all root"; else fail "files:$bad"; fi

keys=$(awk '
    /^[[:space:]]*([#;].*)?$/ { next }
    /^[[:space:]]*key[[:space:]]*=/ { n++; v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]*([#;].*)?$/, "", v); if (v != "") set = 1; next }
    { bad = bad " " FNR }
    END { if (bad != "") print "lines" bad; else if (n > 1) print "repeated"; else if (set) print "set"; else print "empty" }' "$DIR/conf/keys.ini" 2>/dev/null)
case $keys in
    set) ok "keys: conf/keys.ini holds the Databento key" ;;
    empty) todo "keys: conf/keys.ini has no key yet; the US venues (XNAS, XCME, XCBO) need the Databento key, the India venues none: vim $DIR/conf/keys.ini, write key = db-..." ;;
    repeated) fail "keys: conf/keys.ini has more than one key line; it holds one: key = db-..." ;;
    *) fail "keys: conf/keys.ini line(s)${keys#lines} are not key = ...; it holds one line, key = db-... (no sections)" ;;
esac

sinks=$(cd "$DIR/conf/sinks" 2>/dev/null && ls -- *.ini 2>/dev/null | tr '\n' ' ')
if [[ -n $sinks ]]; then ok "sinks: $sinks"
else todo "sinks: none in conf/sinks/, so load delivers nothing; copy the ones you deliver to from conf/sinks/*.ini.example to <name>.ini and fill them in"
fi

data_dir=$(sed -n 's/^[[:space:]]*data_dir[[:space:]]*=[[:space:]]*\([^[:space:]#;]*\).*/\1/p' "$DIR/conf/config.ini" 2>/dev/null | head -n 1)
out=$("$DIR/bin/securities" --config="$DIR/conf/config.ini" check-state 2>&1)
tally=$(grep -o '[0-9]* check(s): [0-9]* pass, [0-9]* fail, [0-9]* warn' <<<"$out" | tail -n 1)
if grep -q -- '-- run init-state' <<<"$out"; then
    todo "state: no numbering state in ${data_dir:-$DIR/state/data}, so normalize and load refuse to run; create it (the tokens start from the beginning): $DIR/bin/securities --config=$DIR/conf/config.ini --keys=$DIR/conf/keys.ini init-state --reason \"install $(cat "$DIR/VERSION")\""
elif [[ -n $tally && $tally == *" 0 fail,"* ]]; then
    days=$(find "${data_dir:-$DIR/state/data}" -mindepth 1 -maxdepth 1 -type d -name '20[0-9][0-9][0-1][0-9][0-3][0-9]' 2>/dev/null | sort)
    ok "state: check-state $tally; $(grep -c . <<<"$days") day(s) in ${data_dir:-$DIR/state/data}, latest $(basename "$(tail -n 1 <<<"$days")" 2>/dev/null)"
else
    fail "state: check-state ${tally:-did not run}: $(grep -m 3 -E 'FAIL|error' <<<"$out" | tr '\n' ' ')"
fi

if ! command -v crontab >/dev/null; then
    todo "cron: no crontab on this host (apt-get install cron), so nothing runs bin/day.sh"
elif (( $(crontab -l -u root 2>/dev/null | grep -v '^[[:space:]]*#' | grep -c -F "$DIR/bin/day.sh") > 0 )); then
    ok "cron: root's crontab runs $DIR/bin/day.sh"
else
    todo "cron: nothing in root's crontab runs $DIR/bin/day.sh (deploy/RUNBOOK.md, Scheduling)"
fi

free_gb=$(( $(df -Pk "$DIR" | awk 'NR == 2 {print $4}') / 1048576 ))
if (( free_gb >= 1 )); then ok "disk: $free_gb GB free for $DIR ($(du -sh "$DIR" 2>/dev/null | cut -f1) used)"
else fail "disk: less than 1 GB free for $DIR"
fi

echo "healthcheck: $n_ok ok, $n_todo todo, $n_fail FAIL"
(( n_fail == 0 ))
