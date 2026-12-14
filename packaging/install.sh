#!/bin/sh
# Install this securities release on an Ubuntu 22.04 host, as root, from the unpacked tarball:
#
#   sha256sum -c SHA256SUMS --ignore-missing
#   tar -xzf securities_<v>_ubuntu22.04_amd64.tar.gz
#   securities_<v>_ubuntu22.04_amd64/install.sh
#
# It always installs into /root/Securities and touches nothing outside it: no ldconfig, no
# LD_LIBRARY_PATH, nothing in /usr.
#
#   /root/Securities/bin/securities  the program; finds its libraries in ../lib by itself
#   /root/Securities/lib/            every library it needs beyond glibc
#   /root/Securities/share/          config, keys, sink and symbol templates; basket definitions
#   /root/Securities/conf/           config.ini, keys.ini, sinks/, symbols/: made once, never overwritten
#   /root/Securities/state/          data/ (numbering state in data/_state/), contracts/, logs/, reports/
#
# Installing again, or the next version, replaces bin/, lib/ and share/ and leaves conf/ and
# state/ as they are. It refuses while a run holds the numbering lock, and changes nothing if a
# check fails.
set -eu
umask 022
DIR=/root/Securities

die() {
    printf '\n*** install.sh FAILED: %s\n\n' "$1" >&2
    exit 1
}

case "${1:-}" in
    "") ;;
    -h | --help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "install.sh takes no arguments: it always installs into $DIR (see --help)" ;;
esac
[ "$(id -u)" -eq 0 ] || die "run install.sh as root (sudo -i, then run it again)"
here=$(cd "$(dirname "$0")" && pwd)
version=$(cat "$here/VERSION")
[ -e /usr/share/zoneinfo/Asia/Kolkata ] || die "no tz database on this host: apt-get install tzdata"

if [ -e "$DIR" ] && [ ! -x "$DIR/bin/securities" ] && [ -n "$(ls -A "$DIR")" ]; then
    die "$DIR holds something other than a securities install; move it away first"
fi

data_dir=$DIR/state/data
if [ -f "$DIR/conf/config.ini" ]; then
    d=$(sed -n 's/^[[:space:]]*data_dir[[:space:]]*=[[:space:]]*\([^[:space:]#;]*\).*/\1/p' "$DIR/conf/config.ini" | head -n 1)
    [ -z "$d" ] || data_dir=$d
fi
if [ -e "$data_dir/_state/.lock" ]; then
    exec 9<"$data_dir/_state/.lock"
    flock -n 9 || die "a securities run holds $data_dir/_state/.lock; install when it has finished"
fi

if ldd "$here/bin/securities" | grep 'not found' >&2; then
    die "the program needs a library this host does not have (above)"
fi
if ldd "$here/bin/securities" | sed 's|/bin/\.\./lib/|/lib/|' | grep '=> /' | grep -v -F "=> $here/lib/" |
    grep -v -E '/(libc|libm|libdl|libpthread|librt|libresolv|libutil)\.so' >&2; then
    die "the program loads a library from outside its own lib/ (above)"
fi
"$here/bin/securities" --version >/dev/null || die "the program does not run on this host (Ubuntu 22.04 or newer, x86_64)"

mkdir -p "$DIR"
for d in bin lib share; do
    rm -rf "$DIR/$d.new"
    cp -R "$here/$d" "$DIR/$d.new"
done
chown -R root:root "$DIR/bin.new" "$DIR/lib.new" "$DIR/share.new"
find "$DIR/bin.new" "$DIR/lib.new" "$DIR/share.new" -type d -exec chmod 755 {} +
find "$DIR/lib.new" "$DIR/share.new" -type f -exec chmod 644 {} +
chmod 755 "$DIR/bin.new/securities"
for d in bin lib share; do
    rm -rf "$DIR/$d" && mv "$DIR/$d.new" "$DIR/$d"
done
for f in VERSION BUILD_SHA LICENSE THIRD_PARTY_NOTICES.txt; do install -m 644 "$here/$f" "$DIR/$f"; done

mkdir -p "$DIR/conf/sinks" "$DIR/conf/symbols" \
    "$DIR/state/data" "$DIR/state/contracts" "$DIR/state/logs" "$DIR/state/reports"
seed() {
    if [ -e "$2" ]; then echo "  kept    $2"; else cp "$1" "$2" && echo "  created $2"; fi
}
seed "$DIR/share/conf/config.ini.example" "$DIR/conf/config.ini"
seed "$DIR/share/conf/keys.ini.example" "$DIR/conf/keys.ini"
chmod 600 "$DIR/conf/keys.ini"
for f in "$DIR"/share/conf/symbols/*.txt.example; do seed "$f" "$DIR/conf/symbols/$(basename "$f" .example)"; done
cp "$DIR"/share/conf/sinks/*.ini.example "$DIR/conf/sinks/"

"$DIR/bin/securities" --version
cat <<EOF

Installed securities $version in $DIR.
Fill in $DIR/conf/keys.ini and the sinks you deliver to. On a new host, once:

  /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --reason "first run on this host"
EOF
