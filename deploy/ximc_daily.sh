#!/bin/bash
# /root/AlgoFusion/ximc_daily.sh: the daily XIMC (MCX) run on Securities 20261217.1 and later, Postgres plugin only.
#
#   /root/AlgoFusion/ximc_daily.sh             the day is today in India
#   /root/AlgoFusion/ximc_daily.sh 20261217    any other day
#
# Before it runs, the day's MCX zip (ZippedDownload.zip, or any other name, holding MCXScrips.bcp)
# is placed in /root/Securities/state/data/YYYYMMDD/MCX/, the only .zip in that folder. The script
# does four steps, in this order, and stops at the first one that fails. Written out by hand for
# 20261217, they are:
#
# 1. Normalize XIMC from the zip's MCXScrips.bcp:
#
#      /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini normalize --venue XIMC --date-dir 20261217 --only normalize-mcx-contract --reason "daily XIMC"
#
#    It writes /root/Securities/state/data/20261217/TRANSFORM/normalized/XIMC-MCX.parquet.
#    counterTokenV2 is MCX's own token from the file: no counter token is generated and the
#    numbering state is not changed. --only normalize-mcx-contract skips the CSV export.
#    securities exits 0 even when it finds no zip or skips a bad one, so the script fails unless
#    the output says "Wrote N rows to XIMC-MCX.parquet" and holds no CRITICAL line.
#
# 2. Check the tokens:
#
#      /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-tokens --venue XIMC --dates 20261217
#
#    "own tokens" (MCX's own, not numbered), every row has a token, each token fits in int32 and
#    names one contract, and no other venue of the day uses it. Any FAIL stops the run before
#    anything reaches Postgres. The report goes to /root/Securities/state/reports/.
#
# 3. Push to Postgres through the plugin sink only (no ClickHouse, no tokenmap):
#
#      /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini load --venue XIMC --date-dir 20261217 --sink postgres-plugin-ximc
#
#    It writes /root/Securities/state/data/20261217/TRANSFORM/plugin/XIMC-MCX.parquet and upserts
#    it on (token, trade_date) into the schema.table named in
#    /root/Securities/conf/sinks/postgres-plugin-ximc.ini. The script fails unless securities
#    exits 0 and reports "Upserted N rows" with N above 0.
#
# 4. Health check, with psql on the sink's database_url (never printed):
#
#      psql "<database_url>" -c "SELECT ... FROM <schema>.<table> WHERE trade_date = DATE '2026-12-17' AND exch = 'XIMC'"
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
# Everything it prints also goes to /root/Securities/state/logs/ximc_daily_YYYYMMDD_HHMMSS.log,
# beside securities' own logs. Run it as root: Securities lives in /root/Securities.
#
# Keep this script in /root/AlgoFusion, outside /root/Securities: every install.sh deletes
# that folder, conf/ and state/ included. After every install, once, before the first run:
#   - [venue.XIMC] in /root/Securities/conf/config.ini: feed = mcx and enabled = 1;
#   - the sink file /root/Securities/conf/sinks/postgres-plugin-ximc.ini (chmod 600):
#
#       [sink]
#       type         = postgres-plugin
#       market       = XIMC
#       venue_id     = 20
#       database_url = postgres://USER:PASSWORD@HOST:5432/DATABASE?sslmode=disable
#       schema       = public
#       table        = resultset
#       create_table = 0
#
#     (create_table = 1 only when the table does not exist yet);
#   - the state: /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --reason "install"
# and psql once on the host (apt-get install -y postgresql-client).
set -euo pipefail
shopt -s nullglob nocaseglob

die() {
    printf '\n*** ximc_daily.sh FAILED: %s\n\n' "$1" >&2
    exit 1
}

[ $# -le 1 ] || die "usage: /root/AlgoFusion/ximc_daily.sh [YYYYMMDD]"
DAY=${1:-$(TZ=Asia/Kolkata date +%Y%m%d)}
[[ $DAY =~ ^20[0-9]{2}(0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])$ ]] || die "not a day: $DAY (YYYYMMDD)"
[ "$(id -u)" -eq 0 ] || die "run this as root: Securities lives in /root/Securities"
command -v psql >/dev/null || die "psql is needed for the health check: apt-get install -y postgresql-client"
[ -x /root/Securities/bin/securities ] || die "no /root/Securities/bin/securities: install Securities first"
[ -f /root/Securities/conf/config.ini ] || die "no /root/Securities/conf/config.ini"
sed -n '/^\[venue\.XIMC\]/,/^\[/p' /root/Securities/conf/config.ini | grep -q '^feed[[:space:]]*=[[:space:]]*mcx' ||
    die "/root/Securities/conf/config.ini: set feed = mcx under [venue.XIMC] (feed = fyers numbers XIMC from the state instead of MCX's own tokens)"
sed -n '/^\[venue\.XIMC\]/,/^\[/p' /root/Securities/conf/config.ini | grep -q '^enabled[[:space:]]*=[[:space:]]*1' ||
    die "/root/Securities/conf/config.ini: set enabled = 1 under [venue.XIMC]"
[ -d /root/Securities/state/data/_state ] ||
    die "no state in /root/Securities/state/data/_state: after every install, run once
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --reason \"install\""
if ! { [ -f /root/Securities/conf/sinks/postgres-plugin-ximc.ini ] &&
       grep -q '^\[sink\]' /root/Securities/conf/sinks/postgres-plugin-ximc.ini &&
       grep -q '^type[[:space:]]*=[[:space:]]*postgres-plugin' /root/Securities/conf/sinks/postgres-plugin-ximc.ini &&
       grep -q '^market[[:space:]]*=[[:space:]]*XIMC' /root/Securities/conf/sinks/postgres-plugin-ximc.ini; }; then
    die "/root/Securities/conf/sinks/postgres-plugin-ximc.ini must be the XIMC Postgres sink file. Write it as:

[sink]
type         = postgres-plugin
market       = XIMC
venue_id     = 20
database_url = postgres://USER:PASSWORD@HOST:5432/DATABASE?sslmode=disable
schema       = public
table        = resultset
create_table = 0

then chmod 600 /root/Securities/conf/sinks/postgres-plugin-ximc.ini (create_table = 1 only when the table does not exist yet)"
fi
URL=$(sed -n 's/^database_url[[:space:]]*=[[:space:]]*//p' /root/Securities/conf/sinks/postgres-plugin-ximc.ini | sed 's/[[:space:]][#;].*$//; s/[[:space:]]*$//')
SCHEMA=$(sed -n 's/^schema[[:space:]]*=[[:space:]]*\([A-Za-z0-9_]*\).*/\1/p' /root/Securities/conf/sinks/postgres-plugin-ximc.ini)
TABLE=$(sed -n 's/^table[[:space:]]*=[[:space:]]*\([A-Za-z0-9_]*\).*/\1/p' /root/Securities/conf/sinks/postgres-plugin-ximc.ini)
[ -n "$URL" ] && [ -n "$SCHEMA" ] && [ -n "$TABLE" ] ||
    die "/root/Securities/conf/sinks/postgres-plugin-ximc.ini: database_url, schema and table must all be set"

mkdir -p /root/Securities/state/logs
exec 9>/root/Securities/state/logs/.ximc_daily.lock
flock -n 9 || die "another ximc_daily.sh is running"
exec > >(tee -a "/root/Securities/state/logs/ximc_daily_${DAY}_$(date +%Y%m%d_%H%M%S).log") 2>&1
echo "== XIMC $DAY, $(date '+%Y-%m-%d %H:%M:%S %Z'), $(/root/Securities/bin/securities --version)"

ZIPS=("/root/Securities/state/data/$DAY/MCX"/*.zip)
[ ${#ZIPS[@]} -eq 1 ] ||
    die "/root/Securities/state/data/$DAY/MCX/ must hold exactly one .zip (the day's ZippedDownload.zip), it holds ${#ZIPS[@]}"
echo "  zip  ${ZIPS[0]} ($(stat -c %s "${ZIPS[0]}") bytes)"

echo
echo "== 1/4 normalize XIMC (MCX's own tokens, no counter token generated)"
OUT=$(/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini normalize --venue XIMC --date-dir "$DAY" --only normalize-mcx-contract --reason "ximc_daily.sh: $(basename "${ZIPS[0]}")" 2>&1) ||
    { echo "$OUT"; die "normalize exited non-zero (above)"; }
echo "$OUT"
if grep -q CRITICAL <<< "$OUT"; then die "normalize skipped XIMC: $(grep -m1 CRITICAL <<< "$OUT" | sed 's/^ *//')"; fi
NORMALIZED=$(sed -n 's/.*Wrote \([0-9,]*\) rows to XIMC-MCX\.parquet.*/\1/p' <<< "$OUT" | tr -d ,)
[ -n "$NORMALIZED" ] || die "normalize wrote no XIMC-MCX.parquet (above)"
WARNINGS=$(grep WARNING <<< "$OUT" | sed 's/^ *WARNING: */normalize: /' || true)

echo
echo "== 2/4 check-tokens XIMC"
OUT=$(/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-tokens --venue XIMC --dates "$DAY" 2>&1) ||
    { echo "$OUT"; die "check-tokens failed (FAIL lines above): nothing was pushed to Postgres"; }
echo "$OUT"
grep -q "own tokens" <<< "$OUT" || die "check-tokens did not confirm MCX's own tokens (above): nothing was pushed to Postgres"

echo
echo "== 3/4 push to Postgres, postgres-plugin-ximc only ($SCHEMA.$TABLE)"
OUT=$(/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini load --venue XIMC --date-dir "$DAY" --sink postgres-plugin-ximc 2>&1) ||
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
echo "  normalized  $NORMALIZED rows -> /root/Securities/state/data/$DAY/TRANSFORM/normalized/XIMC-MCX.parquet"
echo "  tokens      MCX's own (check-tokens passed)"
echo "  plugin      $PLUGIN rows -> /root/Securities/state/data/$DAY/TRANSFORM/plugin/XIMC-MCX.parquet"
echo "  postgres    $ROWS XIMC rows in $SCHEMA.$TABLE for $DAY ($UPSERTED upserted by this run)"
if [ "$LAST" = - ]; then echo "  last day    none earlier in $SCHEMA.$TABLE"; else echo "  last day    ${LAST%%:*}, ${LAST##*:} rows"; fi
if [ -n "$WARNINGS" ]; then sed '/^$/d; s/^/  WARNING     /' <<< "$WARNINGS"; fi
if [ -n "$FAILS" ]; then
    printf '%s' "$FAILS"
    die "the health check failed (FAIL lines above)"
fi
echo
echo "XIMC $DAY OK"
