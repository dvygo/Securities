#!/bin/sh
# Install this securities release on an Ubuntu 22.04 host. Unzip the release, go into its
# folder and run this script there as root:
#
#   unzip Securities_<v>.zip
#   cd Securities_<v>
#   sudo ./install.sh
#
# It always installs into /root/Securities and starts from nothing: if /root/Securities
# exists, all of it is deleted first, conf/ (keys.ini, config.ini, sinks, symbol lists) and
# state/ (the numbering state and every day's files) included. Copy away anything you want to
# keep before running it. Nothing outside /root/Securities is touched: no ldconfig, no
# LD_LIBRARY_PATH, nothing in /usr.
#
#   /root/Securities/bin/securities  the program; finds its libraries in ../lib by itself
#   /root/Securities/bin/day.sh      one venue's day: download, normalize, check-state, load
#   /root/Securities/lib/            every library it needs beyond glibc
#   /root/Securities/share/          config, keys, sink and symbol templates; basket definitions
#   /root/Securities/conf/           config.ini, keys.ini (0600), sinks/, symbols/, from the templates
#   /root/Securities/state/          data/, contracts/, logs/, reports/, empty
#   /root/Securities/healthcheck.sh  the checks install.sh ends with; run it again any time
#
# Before it deletes anything it checks this folder and the host: root, no arguments, this
# folder outside /root/Securities, the tz database, every library resolving from this
# folder's own lib/, the program running here, and nothing running from /root/Securities or
# holding the numbering lock. If one of those fails, nothing is changed. It ends with
# healthcheck.sh (ok, todo and FAIL lines) and exits 1 if a check FAILs.
set -eu
umask 022
DIR=/root/Securities

die() {
    printf '\n*** install.sh FAILED: %s\n*** Nothing was changed.\n\n' "$1" >&2
    exit 1
}

case "${1:-}" in
    "") ;;
    -h | --help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
    *) die "install.sh takes no arguments: it always installs into $DIR (see --help)" ;;
esac
[ "$(id -u)" -eq 0 ] || die "run install.sh as root: sudo ./install.sh"
here=$(cd "$(dirname "$0")" && pwd -P)
case "$here/" in
    "$DIR"/*) die "this folder is inside $DIR, which install.sh deletes; unzip the release somewhere else, such as /root, and run it from there" ;;
esac

for f in bin/securities bin/day.sh healthcheck.sh VERSION BUILD_SHA LICENSE THIRD_PARTY_NOTICES.txt \
    share/conf/config.ini.example share/conf/keys.ini.example; do
    [ -e "$here/$f" ] || die "this folder has no $f; unzip the release again"
done
[ -x "$here/bin/securities" ] || die "bin/securities is not executable; unzip the release with unzip"
version=$(cat "$here/VERSION")
[ -e /usr/share/zoneinfo/Asia/Kolkata ] || die "no tz database on this host: apt-get install tzdata"
if ldd "$here/bin/securities" | grep 'not found' >&2; then
    die "the program needs a library that is neither in this folder's lib/ nor on this host (above)"
fi
if ldd "$here/bin/securities" | sed 's|/bin/\.\./lib/|/lib/|' | grep '=> /' | grep -v -F "=> $here/lib/" |
    grep -v -E '/(libc|libm|libdl|libpthread|librt|libresolv|libutil)\.so' >&2; then
    die "the program loads a library from outside this folder's lib/ (above)"
fi
"$here/bin/securities" --version >/dev/null 2>&1 || die "the program does not run on this host (Ubuntu 22.04 or newer, x86_64)"

running=""
for p in /proc/[0-9]*; do
    exe=$(readlink "$p/exe" 2>/dev/null) || continue
    case $exe in
        "$DIR/bin/securities" | "$DIR/bin/securities (deleted)") running="$running ${p#/proc/}" ;;
        *) tr '\0' ' ' <"$p/cmdline" 2>/dev/null | grep -q -F "$DIR/bin/day.sh" && running="$running ${p#/proc/}" ;;
    esac
done
[ -z "$running" ] || die "securities is running from $DIR/bin (pid$running); install when it has finished"
data_dir=$DIR/state/data
if [ -f "$DIR/conf/config.ini" ]; then
    d=$(sed -n 's/^[[:space:]]*data_dir[[:space:]]*=[[:space:]]*\([^[:space:]#;]*\).*/\1/p' "$DIR/conf/config.ini" | head -n 1)
    [ -z "$d" ] || data_dir=$d
fi
if [ -e "$data_dir/_state/.lock" ]; then
    exec 9<"$data_dir/_state/.lock"
    flock -n 9 || die "a securities run holds $data_dir/_state/.lock; install when it has finished"
fi
echo "ok:   this folder: securities $version, $(ls "$here/lib" | wc -l) libraries in lib/, runs on this host"

trap 'printf "\n*** install.sh stopped part-way: %s is incomplete. Fix the cause above and run install.sh again.\n\n" "$DIR" >&2' EXIT
if [ -e "$DIR" ] || [ -L "$DIR" ]; then
    old=$(cat "$DIR/VERSION" 2>/dev/null || echo "unknown version")
    files=$(find "$DIR" -type f | wc -l)
    size=$(du -sh "$DIR" | cut -f1)
    rm -rf "$DIR"
    echo "ok:   deleted the old $DIR (securities $old: $files files, $size)"
    case "$data_dir/" in
        "$DIR"/*) ;;
        *) echo "note: the old config.ini kept its state in $data_dir, outside $DIR; that tree was not touched" ;;
    esac
else
    echo "ok:   no old $DIR to delete"
fi

mkdir "$DIR"
cp -R "$here/bin" "$here/lib" "$here/share" "$DIR/"
for f in VERSION BUILD_SHA LICENSE THIRD_PARTY_NOTICES.txt healthcheck.sh; do cp "$here/$f" "$DIR/$f"; done
mkdir -p "$DIR/conf/sinks" "$DIR/conf/symbols" \
    "$DIR/state/data" "$DIR/state/contracts" "$DIR/state/logs" "$DIR/state/reports"
cp "$DIR/share/conf/config.ini.example" "$DIR/conf/config.ini"
cp "$DIR/share/conf/keys.ini.example" "$DIR/conf/keys.ini"
for f in "$DIR"/share/conf/symbols/*.txt.example; do cp "$f" "$DIR/conf/symbols/$(basename "$f" .example)"; done
cp "$DIR"/share/conf/sinks/*.ini.example "$DIR/conf/sinks/"
chown -R root:root "$DIR"
find "$DIR" -type d -exec chmod 755 {} +
find "$DIR" -type f -exec chmod 644 {} +
chmod 755 "$DIR/bin/securities" "$DIR/bin/day.sh" "$DIR/healthcheck.sh"
chmod 600 "$DIR/conf/keys.ini"
trap - EXIT
echo "ok:   installed securities $version in $DIR: $(find "$DIR" -type f | wc -l) files, conf/ from the templates, state/ empty"
echo
exec "$DIR/healthcheck.sh"
