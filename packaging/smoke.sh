#!/bin/bash
# The release smoke test, run by release.sh as root on a bare ubuntu:22.04 with the zip in
# /dist and the test fixture in /fixture. The host gets nothing but tzdata and unzip, plus an
# account `ops` to show that install.sh refuses anyone but root.
#
# The zip unpacks into one folder holding install.sh, healthcheck.sh and bin/day.sh, all
# executable. install.sh must refuse when not root, when given an argument, when its folder is
# inside /root/Securities, while a run holds the numbering lock, and when its own folder is
# broken, and a refused install changes nothing. Installed, bin/securities is 0755 root, lib/
# 0644 root, keys.ini 0600, and the program finds every library beyond glibc in
# /root/Securities/lib by itself (DT_RPATH $ORIGIN/../lib): no LD_LIBRARY_PATH, nothing
# registered with ldconfig, nothing in /usr. A copy of bin/ and lib/ anywhere else still
# resolves from its own lib/. install.sh ends with healthcheck.sh: no FAIL, a todo for the
# keys and for init-state. Then a day of the fixture is numbered end to end and healthcheck.sh
# shows check-state passing; a reinstall deletes everything, edited keys and the numbering
# state included, and starts over; and the 7.x fixture migrates.
set -euo pipefail
name=$1
DIR=/root/Securities
apt-get update -qq >/dev/null && apt-get install -y -qq tzdata unzip >/dev/null 2>&1
useradd -m ops
fail() { echo "smoke: $*" >&2; exit 1; }
refused() {
    if bash -c "$1" > /tmp/out 2>&1; then fail "not refused: $1"; fi
    grep -q -- "$2" /tmp/out || { echo "smoke: refused without \"$2\": $1" >&2; cat /tmp/out >&2; exit 1; }
    grep -q -- "Nothing was changed" /tmp/out || { echo "smoke: refused without saying nothing changed: $1" >&2; cat /tmp/out >&2; exit 1; }
    echo "refused as it should: $1"
}

cd /tmp && unzip -q "/dist/$name.zip"
P=/tmp/$name
I=$P/install.sh
for f in install.sh healthcheck.sh bin/day.sh bin/securities; do [ -x "$P/$f" ] || fail "$f is not executable after unzip"; done
echo "unzipped $name: $(cd $P && ls | tr '\n' ' ')"

refused "su ops -s /bin/bash -c $I" "run install.sh as root"
refused "$I --prefix /srv/securities" "takes no arguments"
[ ! -e "$DIR" ] || fail "a refused install left $DIR behind"
mkdir -p $DIR && cp -r $P $DIR/
refused "$DIR/$name/install.sh" "inside $DIR"
[ "$(ls -A $DIR)" = "$name" ] || fail "a refused install changed $DIR"
rm -rf $DIR

(cd $P && ./install.sh) > /tmp/install.out || { cat /tmp/install.out; fail "a fresh install failed"; }
cat /tmp/install.out
grep -q "^ok:   no old $DIR to delete" /tmp/install.out || fail "a fresh install did not say there was nothing to delete"
grep -q '^healthcheck: .*, 0 FAIL$' /tmp/install.out || fail "healthcheck after a fresh install"
grep -q '^todo: keys: ' /tmp/install.out && grep -q '^todo: state: .*init-state' /tmp/install.out ||
    fail "healthcheck after a fresh install has no todo for the keys and init-state"

mode() { stat -c '%a %U' "$1"; }
[ "$(mode $DIR/bin/securities)" = "755 root" ] || fail "bin/securities is $(mode $DIR/bin/securities)"
[ "$(mode $DIR/bin/day.sh)" = "755 root" ] && [ "$(mode $DIR/healthcheck.sh)" = "755 root" ] || fail "day.sh or healthcheck.sh is not 0755 root"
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
grep -q "^securities $(cat $P/VERSION) (" /tmp/version || fail "--version does not name securities $(cat $P/VERSION)"
rc=0; $DIR/bin/securities > /tmp/usage 2>&1 || rc=$?
[ "$rc" = 1 ] && head -n 1 /tmp/usage | grep -q '^usage: securities ' || fail "no arguments: rc $rc, $(head -n 1 /tmp/usage)"
rc=0; $DIR/bin/day.sh > /tmp/usage 2>&1 || rc=$?
[ "$rc" = 2 ] && grep -q 'usage: /root/Securities/bin/day.sh MIC' /tmp/usage || fail "day.sh with no MIC: rc $rc"
D=$DIR/state/data
mkdir -p $D/20261103 && cp -r /fixture/state7x/20261103/X* $D/20261103/
$S init-state --reason 'release smoke test' > /dev/null
for v in XNSE XBOM XIMC; do $S normalize --venue $v --date-dir 20261103 --reason 'release smoke test' > /dev/null; done
for c in check-state 'check-tokens --venue XNSE --dates 20261103' 'check-lineage --venue XNSE --dates 20261103'; do
    out=$($S $c | grep 'check(s):'); echo "$c: $out"
done
sed -i 's|^key =.*|key = db-smoke-not-a-key   # edited on this host|' $DIR/conf/keys.ini
$DIR/healthcheck.sh > /tmp/hc.out || { cat /tmp/hc.out; fail "healthcheck after a numbered day"; }
grep -q '^ok:   state: check-state 11 check(s): 11 pass, 0 fail' /tmp/hc.out && grep -q '^ok:   keys: ' /tmp/hc.out ||
    { cat /tmp/hc.out; fail "healthcheck does not show the numbered day"; }
echo "after a numbered day, $(grep '^ok:   state' /tmp/hc.out)"

flock $D/_state/.lock sleep 4 &
holder=$!
sleep 1
refused "$I" "holds $D/_state/.lock"
wait $holder
cp -r $P /tmp/broken && rm /tmp/broken/lib/libduckdb.so
refused "/tmp/broken/install.sh" "library"
ls -A $D/_state | grep -q . || fail "a refused install touched the state"
grep -q '# edited on this host' $DIR/conf/keys.ini || fail "a refused install touched conf/"

touch $DIR/marker $DIR/conf/sinks/extra.ini
(cd $P && ./install.sh) > /tmp/install.out || { cat /tmp/install.out; fail "a reinstall failed"; }
grep -q "^ok:   deleted the old $DIR (securities $(cat $P/VERSION): " /tmp/install.out || fail "a reinstall did not say what it deleted"
cmp -s $DIR/conf/keys.ini $DIR/share/conf/keys.ini.example || fail "a reinstall kept the edited keys.ini"
[ ! -e $DIR/marker ] && [ ! -e $DIR/conf/sinks/extra.ini ] || fail "a reinstall left old files behind"
[ -z "$(ls -A $D)" ] || fail "a reinstall left state/data: $(ls -A $D)"
[ "$(mode $DIR/conf/keys.ini)" = "600 root" ] || fail "a reinstall left keys.ini $(mode $DIR/conf/keys.ini)"
grep -q '^todo: state: .*init-state' /tmp/install.out || fail "after a reinstall healthcheck does not ask for init-state"
echo "a reinstall deleted everything and started over: $(grep '^ok:   deleted' /tmp/install.out | cut -c7-); $(grep '^healthcheck:' /tmp/install.out)"

mkdir -p /tmp/m && cp -r /fixture/state7x /tmp/m/data && sed 's|^data_dir .*|data_dir = /tmp/m/data|' $DIR/conf/config.ini > /tmp/m/config.ini
M="$DIR/bin/securities --config=/tmp/m/config.ini"
$M migrate-state --reason 'release smoke test' | tail -n 1
for v in XNSE XBOM XIMC; do $M normalize --venue $v --date-dir 20261103 --reason 'release smoke test' > /dev/null; done
out=$($M check-state | grep 'check(s):'); echo "after migrate-state, check-state: $out"
echo "smoke test passed"
