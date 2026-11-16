#!/bin/bash
# /home/rawat/DEV-SETUP/ximc_daily.sh: the daily XIMC (MCX) run, Postgres plugin only.
#
#   /home/rawat/DEV-SETUP/ximc_daily.sh              the day is today in India
#   /home/rawat/DEV-SETUP/ximc_daily.sh 20261106     any other day
#
# PCG creates /home/rawat/DEV-SETUP/YYYYMMDD/ and places the day's BOD zip in it (one .zip, any
# name). The script does four steps, in this order, and stops at the first one that fails.
# Written out by hand for 20261106, they are:
#
# 1. Copy the zip to where premarket looks for it:
#
#      mkdir -p /home/rawat/DEV-SETUP/contracts/state/data/20261106/MCX
#      cp /home/rawat/DEV-SETUP/20261106/ZippedDownload.zip /home/rawat/DEV-SETUP/contracts/state/data/20261106/MCX/
#
#    It refuses when /home/rawat/DEV-SETUP/20261106/ is missing or holds no .zip or more than one,
#    and when .../state/data/20261106/MCX/ already holds a zip of another name (premarket refuses
#    two). The same name is overwritten, so a corrected zip from PCG can be run again.
#
# 2. Normalize XIMC from the zip's MCXScrips.bcp:
#
#      /home/rawat/DEV-SETUP/contracts/bin/premarket --config=/home/rawat/DEV-SETUP/contracts/conf/config.ini normalize --venue XIMC --date-dir 20261106 --only normalize-mcx-contract --reason "daily XIMC"
#
#    It writes /home/rawat/DEV-SETUP/contracts/state/data/20261106/TRANSFORM/normalized/XIMC-MCX.parquet.
#    counterTokenV2 is MCX's own token from the file: no counter token is generated and the
#    numbering state is not changed. --only normalize-mcx-contract skips the CSV export.
#    premarket exits 0 even when it finds no zip or skips a bad one, so the script fails unless
#    the output says "Wrote N rows to XIMC-MCX.parquet" and holds no CRITICAL line.
#
# 3. Push to Postgres through the plugin sink only (no ClickHouse, no tokenmap):
#
#      /home/rawat/DEV-SETUP/contracts/bin/premarket --config=/home/rawat/DEV-SETUP/contracts/conf/config.ini load --venue XIMC --date-dir 20261106 --sink postgres-plugin-ximc
#
#    It writes /home/rawat/DEV-SETUP/contracts/state/data/20261106/TRANSFORM/plugin/XIMC-MCX.parquet
#    and upserts it on (token, trade_date) into the schema.table named in
#    /home/rawat/DEV-SETUP/contracts/conf/sinks/postgres-plugin-ximc.ini. The script fails unless
#    premarket exits 0 and reports "Upserted N rows" with N above 0.
#
# 4. Health check, with psql on the sink's database_url (never printed):
#
#      psql "<database_url>" -c "SELECT ... FROM <schema>.<table> WHERE trade_date = DATE '2026-11-06' AND exch = 'XIMC'"
#
#    It prints two result sets: the day's rows per segment, insttype and optiontype with the
#    first and last expiry, and ten sample rows (futures first, nearest expiry first).
#    It FAILS when:
#      - the table holds a different number of XIMC rows for the day than step 3 upserted (rows
#        left from an earlier load of the same day with another zip);
#      - a row has token 0 or below;
#      - a row expired before the day;
#      - the plugin file has more rows than normalize wrote.
#    It WARNS, and still passes, when normalize warned (a zip dated days ago), when the table
#    also holds other venues' rows for the day, or when the row count moved more than 20% from
#    the last earlier day in the table.
#
# Exit status: 0 when all four steps pass; 1 otherwise, and the last line says which and why.
# Everything it prints also goes to /home/rawat/DEV-SETUP/contracts/state/logs/ximc_daily_YYYYMMDD_HHMMSS.log,
# beside premarket's own logs. Run it as rawat, never as root or with sudo.
#
# The folders come from config.ini's [paths] (data_dir, logs_dir, sinks_dir), read the way
# premarket reads them; the full paths above are what they are on this host. Postgres is not in
# config.ini: premarket's load reads it from the sink file
# /home/rawat/DEV-SETUP/contracts/conf/sinks/postgres-plugin-ximc.ini, which must hold
#
#   [sink]
#   type         = postgres-plugin
#   market       = XIMC
#   venue_id     = 20
#   database_url = postgres://USER:PASSWORD@HOST:5432/DATABASE?sslmode=disable
#   schema       = public
#   table        = contracts_ximc
#   create_table = 0
#
# (create_table = 1 only when the table does not exist yet; chmod 600 the file.)
#
# Needs, once: [venue.XIMC] feed = mcx in /home/rawat/DEV-SETUP/contracts/conf/config.ini; the
# sink file above; the numbering state (premarket init-state, already done on this host); psql
# (sudo apt-get install -y postgresql-client).
set -euo pipefail
shopt -s nullglob nocaseglob

die() {
    printf '\n*** ximc_daily.sh FAILED: %s\n\n' "$1" >&2
    exit 1
}

[ $# -le 1 ] || die "usage: /home/rawat/DEV-SETUP/ximc_daily.sh [YYYYMMDD]"
DAY=${1:-$(TZ=Asia/Kolkata date +%Y%m%d)}
[[ $DAY =~ ^20[0-9]{2}(0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])$ ]] || die "not a day: $DAY (YYYYMMDD)"
[ "$(id -u)" -ne 0 ] || die "run this as rawat, not as root or with sudo"
command -v psql >/dev/null || die "psql is needed for the health check: sudo apt-get install -y postgresql-client"
[ -x /home/rawat/DEV-SETUP/contracts/bin/premarket ] || die "no /home/rawat/DEV-SETUP/contracts/bin/premarket"
[ -f /home/rawat/DEV-SETUP/contracts/conf/config.ini ] || die "no /home/rawat/DEV-SETUP/contracts/conf/config.ini"
DATA=$(sed -n '/^\[paths\]/,/^\[/ s/^data_dir[[:space:]]*=[[:space:]]*\([^[:space:]#;]*\).*/\1/p' /home/rawat/DEV-SETUP/contracts/conf/config.ini)
LOGS=$(sed -n '/^\[paths\]/,/^\[/ s/^logs_dir[[:space:]]*=[[:space:]]*\([^[:space:]#;]*\).*/\1/p' /home/rawat/DEV-SETUP/contracts/conf/config.ini)
SINK=$(sed -n '/^\[paths\]/,/^\[/ s/^sinks_dir[[:space:]]*=[[:space:]]*\([^[:space:]#;]*\).*/\1/p' /home/rawat/DEV-SETUP/contracts/conf/config.ini)/postgres-plugin-ximc.ini
[[ $DATA == /* && $LOGS == /* && $SINK == /* ]] ||
    die "/home/rawat/DEV-SETUP/contracts/conf/config.ini: [paths] data_dir, logs_dir and sinks_dir must be absolute paths"
sed -n '/^\[venue\.XIMC\]/,/^\[/p' /home/rawat/DEV-SETUP/contracts/conf/config.ini | grep -q '^feed[[:space:]]*=[[:space:]]*mcx' ||
    die "/home/rawat/DEV-SETUP/contracts/conf/config.ini: set feed = mcx under [venue.XIMC]"
if ! { [ -f "$SINK" ] && grep -q '^\[sink\]' "$SINK" && grep -q '^type[[:space:]]*=[[:space:]]*postgres-plugin' "$SINK" &&
       grep -q '^market[[:space:]]*=[[:space:]]*XIMC' "$SINK"; }; then
    die "$SINK must be the XIMC Postgres sink file: premarket's load reads Postgres from it, config.ini has no Postgres settings. Write it as:

[sink]
type         = postgres-plugin
market       = XIMC
venue_id     = 20
database_url = postgres://USER:PASSWORD@HOST:5432/DATABASE?sslmode=disable
schema       = public
table        = contracts_ximc
create_table = 0

then chmod 600 $SINK (create_table = 1 only when the table does not exist yet)"
fi
URL=$(sed -n 's/^database_url[[:space:]]*=[[:space:]]*//p' "$SINK" | sed 's/[[:space:]][#;].*$//; s/[[:space:]]*$//')
SCHEMA=$(sed -n 's/^schema[[:space:]]*=[[:space:]]*\([A-Za-z0-9_]*\).*/\1/p' "$SINK")
TABLE=$(sed -n 's/^table[[:space:]]*=[[:space:]]*\([A-Za-z0-9_]*\).*/\1/p' "$SINK")
[ -n "$URL" ] && [ -n "$SCHEMA" ] && [ -n "$TABLE" ] || die "$SINK: database_url, schema and table must all be set"

exec 9>"$LOGS/.ximc_daily.lock"
flock -n 9 || die "another ximc_daily.sh is running"
exec > >(tee -a "$LOGS/ximc_daily_${DAY}_$(date +%Y%m%d_%H%M%S).log") 2>&1
echo "== XIMC $DAY, $(date '+%Y-%m-%d %H:%M:%S %Z')"

echo
echo "== 1/4 copy the zip from /home/rawat/DEV-SETUP/$DAY/"
[ -d "/home/rawat/DEV-SETUP/$DAY" ] || die "no /home/rawat/DEV-SETUP/$DAY: PCG has not placed the day's folder yet"
ZIPS=("/home/rawat/DEV-SETUP/$DAY"/*.zip)
[ ${#ZIPS[@]} -eq 1 ] || die "/home/rawat/DEV-SETUP/$DAY must hold exactly one .zip, it holds ${#ZIPS[@]}"
mkdir -p "$DATA/$DAY/MCX"
for z in "$DATA/$DAY/MCX"/*.zip; do
    [ "$(basename "$z")" = "$(basename "${ZIPS[0]}")" ] ||
        die "$DATA/$DAY/MCX already holds $(basename "$z"), and premarket refuses two zips: delete it if $(basename "${ZIPS[0]}") replaces it"
done
cp "${ZIPS[0]}" "$DATA/$DAY/MCX/"
cmp -s "${ZIPS[0]}" "$DATA/$DAY/MCX/$(basename "${ZIPS[0]}")" || die "the copy differs from ${ZIPS[0]}"
echo "  ${ZIPS[0]} -> $DATA/$DAY/MCX/ ($(stat -c %s "${ZIPS[0]}") bytes)"

echo
echo "== 2/4 normalize XIMC (MCX's own tokens, no counter token generated)"
OUT=$(/home/rawat/DEV-SETUP/contracts/bin/premarket --config=/home/rawat/DEV-SETUP/contracts/conf/config.ini normalize --venue XIMC --date-dir "$DAY" --only normalize-mcx-contract --reason "ximc_daily.sh: $(basename "${ZIPS[0]}")" 2>&1) ||
    { echo "$OUT"; die "normalize exited non-zero (above)"; }
echo "$OUT"
if grep -q CRITICAL <<< "$OUT"; then die "normalize skipped XIMC: $(grep -m1 CRITICAL <<< "$OUT" | sed 's/^ *//')"; fi
NORMALIZED=$(sed -n 's/.*Wrote \([0-9,]*\) rows to XIMC-MCX\.parquet.*/\1/p' <<< "$OUT" | tr -d ,)
[ -n "$NORMALIZED" ] || die "normalize wrote no XIMC-MCX.parquet (above)"
WARNINGS=$(grep WARNING <<< "$OUT" | sed 's/^ *WARNING: */normalize: /' || true)

echo
echo "== 3/4 push to Postgres, postgres-plugin-ximc only ($SCHEMA.$TABLE)"
OUT=$(/home/rawat/DEV-SETUP/contracts/bin/premarket --config=/home/rawat/DEV-SETUP/contracts/conf/config.ini load --venue XIMC --date-dir "$DAY" --sink postgres-plugin-ximc 2>&1) ||
    { echo "$OUT"; die "load exited non-zero (above)"; }
echo "$OUT"
PLUGIN=$(sed -n 's/.*Wrote \([0-9]*\) rows to .*\/plugin\/XIMC-MCX\.parquet.*/\1/p' <<< "$OUT")
UPSERTED=$(sed -n 's/.*Upserted \([0-9]*\) rows from XIMC-MCX\.parquet.*/\1/p' <<< "$OUT")
[ -n "$PLUGIN" ] && [ -n "$UPSERTED" ] || die "load did not report the plugin file and the upsert (above)"
[ "$UPSERTED" -gt 0 ] || die "load upserted 0 rows"

echo
echo "== 4/4 health check: $SCHEMA.$TABLE, trade_date ${DAY:0:4}-${DAY:4:2}-${DAY:6:2}, exch XIMC"
STATS=$(psql -X -q -v ON_ERROR_STOP=1 -At -F' ' -d "$URL" -c "
    SELECT count(*),
           count(*) FILTER (WHERE token <= 0),
           count(*) FILTER (WHERE expirydate ~ '^[0-9]+\$' AND expirydate::bigint > 1 AND expirydate::bigint < extract(epoch FROM DATE '$DAY')),
           (SELECT count(*) FROM \"$SCHEMA\".\"$TABLE\" WHERE trade_date = DATE '$DAY' AND exch IS DISTINCT FROM 'XIMC'),
           coalesce((SELECT trade_date || ':' || count(*) FROM \"$SCHEMA\".\"$TABLE\" WHERE exch = 'XIMC' AND trade_date < DATE '$DAY'
                     GROUP BY trade_date ORDER BY trade_date DESC LIMIT 1), '-')
    FROM \"$SCHEMA\".\"$TABLE\" WHERE trade_date = DATE '$DAY' AND exch = 'XIMC'") ||
    die "the health query on $SCHEMA.$TABLE failed (above)"
read -r ROWS ZERO EXPIRED OTHERS LAST <<< "$STATS"
psql -X -q -v ON_ERROR_STOP=1 -P pager=off -P footer=off -d "$URL" -c "SET TIME ZONE 'Asia/Kolkata'" -c "
    SELECT segment, insttype, optiontype, count(*) AS rows,
           min(to_timestamp(CASE WHEN expirydate::bigint > 1 THEN expirydate::bigint END))::date AS first_expiry,
           max(to_timestamp(CASE WHEN expirydate::bigint > 1 THEN expirydate::bigint END))::date AS last_expiry
    FROM \"$SCHEMA\".\"$TABLE\" WHERE trade_date = DATE '$DAY' AND exch = 'XIMC'
    GROUP BY 1, 2, 3 ORDER BY 1, 2, 3" -c "
    SELECT token, name, insttype, optiontype, strikeprice, lotsize, ticksize, divisor,
           to_timestamp(CASE WHEN expirydate::bigint > 1 THEN expirydate::bigint END)::date AS expiry, fullname
    FROM \"$SCHEMA\".\"$TABLE\" WHERE trade_date = DATE '$DAY' AND exch = 'XIMC'
    ORDER BY (insttype LIKE 'FUT%') DESC, expirydate::bigint, name LIMIT 10" ||
    die "the health query on $SCHEMA.$TABLE failed (above)"

FAILS=""
[ "$ROWS" -eq "$UPSERTED" ] || FAILS+="  FAIL        $SCHEMA.$TABLE holds $ROWS XIMC rows for $DAY but this run upserted $UPSERTED: $((ROWS - UPSERTED)) are left from an earlier load of $DAY and are not in this zip"$'\n'
[ "$ZERO" -eq 0 ] || FAILS+="  FAIL        $ZERO row(s) with token 0 or below"$'\n'
[ "$EXPIRED" -eq 0 ] || FAILS+="  FAIL        $EXPIRED row(s) expired before $DAY"$'\n'
[ "$PLUGIN" -le "$NORMALIZED" ] || FAILS+="  FAIL        the plugin file has $PLUGIN rows, more than the $NORMALIZED normalized"$'\n'
[ "$OTHERS" -eq 0 ] || WARNINGS+=$'\n'"$SCHEMA.$TABLE also holds $OTHERS non-XIMC row(s) for $DAY: XIMC should have a table of its own"
if [ "$LAST" != - ] && { [ $((ROWS * 10)) -lt $((${LAST##*:} * 8)) ] || [ $((ROWS * 10)) -gt $((${LAST##*:} * 12)) ]; }; then
    WARNINGS+=$'\n'"$ROWS rows against ${LAST##*:} on ${LAST%%:*}: the count moved more than 20%"
fi

echo
echo "== summary"
echo "  zip         ${ZIPS[0]}"
echo "  normalized  $NORMALIZED rows -> $DATA/$DAY/TRANSFORM/normalized/XIMC-MCX.parquet"
echo "  plugin      $PLUGIN rows -> $DATA/$DAY/TRANSFORM/plugin/XIMC-MCX.parquet"
echo "  postgres    $ROWS XIMC rows in $SCHEMA.$TABLE for $DAY ($UPSERTED upserted by this run)"
if [ "$LAST" = - ]; then echo "  last day    none earlier in $SCHEMA.$TABLE"; else echo "  last day    ${LAST%%:*}, ${LAST##*:} rows"; fi
if [ -n "$WARNINGS" ]; then sed '/^$/d; s/^/  WARNING     /' <<< "$WARNINGS"; fi
if [ -n "$FAILS" ]; then
    printf '%s' "$FAILS"
    die "the health check failed (FAIL lines above)"
fi
echo
echo "XIMC $DAY OK"
