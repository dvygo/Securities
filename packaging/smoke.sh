#!/bin/bash
# The release smoke test, run by release.sh as root on a bare ubuntu:22.04 with the tarball in
# /dist and the test fixture in /fixture. The host gets nothing but tzdata, plus an account
# `ops` to show that install.sh refuses anyone but root.
#
# install.sh must refuse when not root, when given an argument, when /root/Securities holds
# something else, and while a run holds the numbering lock, and a refused install leaves
# nothing behind. Installed, bin/securities is 0755 root, lib/ 0644 root, keys.ini 0600, and
# the program finds every library beyond glibc in /root/Securities/lib by itself (DT_RPATH
# $ORIGIN/../lib): no LD_LIBRARY_PATH, nothing registered with ldconfig, nothing in /usr. A
# copy of bin/ and lib/ anywhere else still resolves from its own lib/. Then it numbers a day
# of the fixture end to end, reinstalls over it with conf/ and the state untouched, and
# migrates the 7.x fixture.
set -euo pipefail
name=$1
DIR=/root/Securities
apt-get update -qq >/dev/null && apt-get install -y -qq tzdata >/dev/null 2>&1
useradd -m ops
cd /tmp && tar -xzf "/dist/$name.tar.gz"
I=/tmp/$name/install.sh
fail() { echo "smoke: $*" >&2; exit 1; }
refused() {
    if bash -c "$1" > /tmp/out 2>&1; then fail "not refused: $1"; fi
    grep -q -- "$2" /tmp/out || { echo "smoke: refused without \"$2\": $1" >&2; cat /tmp/out >&2; exit 1; }
    echo "refused as it should: $1"
}

refused "su ops -s /bin/bash -c $I" "run install.sh as root"
refused "$I --prefix /srv/securities" "takes no arguments"
[ ! -e "$DIR" ] || fail "a refused install left $DIR behind"
mkdir -p $DIR && echo "someone else's" > $DIR/notes.txt
refused "$I" "holds something other than a securities install"
[ "$(ls -A $DIR)" = notes.txt ] || fail "a refused install changed $DIR"
rm -rf $DIR

"$I" > /tmp/install.out
tail -n 8 /tmp/install.out

mode() { stat -c '%a %U' "$1"; }
[ "$(mode $DIR/bin/securities)" = "755 root" ] || fail "bin/securities is $(mode $DIR/bin/securities)"
for f in "$DIR"/lib/*; do [ "$(mode "$f")" = "644 root" ] || fail "$f is $(mode "$f")"; done
[ "$(mode $DIR/conf/keys.ini)" = "600 root" ] || fail "keys.ini is $(mode $DIR/conf/keys.ini)"
[ "$(stat -c %U $DIR/conf)" = root ] && [ "$(stat -c %U $DIR/state/data)" = root ] || fail "conf/ and state/ are not root's"
grep -q "^baskets_dir *= $DIR/share/baskets" $DIR/conf/config.ini || fail "config.ini does not point at $DIR"
[ ! -e $DIR/libexec ] && [ ! -e $DIR/libs ] || fail "an 8.x libexec/ or libs/ in a fresh install"

unset LD_LIBRARY_PATH
ldd $DIR/bin/securities | sed 's|/bin/\.\./lib/|/lib/|' > /tmp/ldd
if grep 'not found' /tmp/ldd; then fail "a library is missing"; fi
outside=$(grep '=> /' /tmp/ldd | grep -v "=> $DIR/lib/" | grep -v -E '/(libc|libm|libdl|libpthread|librt|libresolv|libutil)\.so' || true)
[ -z "$outside" ] || fail "loaded from outside $DIR/lib: $outside"
grep -q "libduckdb.so => $DIR/lib/libduckdb.so" /tmp/ldd || fail "libduckdb.so is not loaded from $DIR/lib"
ldconfig -p > /tmp/ldcache
if grep libduckdb /tmp/ldcache; then fail "a bundled library is registered with ldconfig"; fi
if find /usr -name 'libduckdb*' | grep .; then fail "a bundled library landed in /usr"; fi
echo "lib/: $(ls $DIR/lib | tr '\n' ' ')"
mkdir -p /opt/moved && cp -r $DIR/bin $DIR/lib /opt/moved/
ldd /opt/moved/bin/securities | sed 's|/bin/\.\./lib/|/lib/|' > /tmp/ldd.moved
grep -q "libduckdb.so => /opt/moved/lib/libduckdb.so" /tmp/ldd.moved || fail "a moved copy does not use its own lib/"
/opt/moved/bin/securities --version > /dev/null && rm -rf /opt/moved

S="$DIR/bin/securities --config=$DIR/conf/config.ini --keys=$DIR/conf/keys.ini"
$S --version | tee /tmp/version
grep -q "^securities $(cat /tmp/$name/VERSION) (" /tmp/version || fail "--version does not name securities $(cat /tmp/$name/VERSION)"
rc=0; $DIR/bin/securities > /tmp/usage 2>&1 || rc=$?
[ "$rc" = 1 ] && head -n 1 /tmp/usage | grep -q '^usage: securities ' || fail "no arguments: rc $rc, $(head -n 1 /tmp/usage)"
D=$DIR/state/data
mkdir -p $D/20261103 && cp -r /fixture/state7x/20261103/X* $D/20261103/
$S init-state --reason 'release smoke test' > /dev/null
for v in XNSE XBOM XIMC; do $S normalize --venue $v --date-dir 20261103 --reason 'release smoke test' > /dev/null; done
for c in check-state 'check-tokens --venue XNSE --dates 20261103' 'check-lineage --venue XNSE --dates 20261103'; do
    out=$($S $c | grep 'check(s):'); echo "$c: $out"
done

flock $D/_state/.lock sleep 4 &
holder=$!
sleep 1
refused "$I" "holds $D/_state/.lock"
wait $holder

echo '# edited on this host' >> $DIR/conf/keys.ini
before=$(md5sum $DIR/conf/config.ini $DIR/conf/keys.ini)
"$I" > /tmp/install.out
[ "$(md5sum $DIR/conf/config.ini $DIR/conf/keys.ini)" = "$before" ] || fail "a reinstall changed conf/"
grep -q "kept    $DIR/conf/keys.ini" /tmp/install.out || fail "a reinstall did not keep keys.ini"
[ "$(mode $DIR/conf/keys.ini)" = "600 root" ] || fail "a reinstall left keys.ini $(mode $DIR/conf/keys.ini)"
out=$($S check-state | grep 'check(s):'); echo "after a reinstall, check-state: $out"

mkdir -p /tmp/m && cp -r /fixture/state7x /tmp/m/data && sed 's|^data_dir .*|data_dir = /tmp/m/data|' $DIR/conf/config.ini > /tmp/m/config.ini
M="$DIR/bin/securities --config=/tmp/m/config.ini"
$M migrate-state --reason 'release smoke test' | tail -n 1
for v in XNSE XBOM XIMC; do $M normalize --venue $v --date-dir 20261103 --reason 'release smoke test' > /dev/null; done
out=$($M check-state | grep 'check(s):'); echo "after migrate-state, check-state: $out"
echo "smoke test passed"
