# Runbook

Every trading day, before the US open, as root. Setup, after every install: [SETUP.md](SETUP.md). How the host stands, any time: `sudo /root/Securities/healthcheck.sh` ([SETUP.md, step 8](SETUP.md#8-schedule-then-the-health-check)).

Every command is `/root/Securities/bin/securities` with the config and keys by full path:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini --version
```

Every run is for one exchange, named with `--venue`: XNAS, XCME, XCBO, XNSE, XBOM, XIMC. There is no run for "all of them".

## When

| | UTC | IST |
|---|---|---|
| XNAS contracts out | ~07:00 | ~12:30 |
| XCBO new listings out | ~13:00 | ~18:30 |
| **Run** | **13:05–14:00** | **18:35–19:30** |
| US open | 14:30 | 20:00 |

US standard time, from 2026-11-01 (XNAS's re-send landed at 06:56Z on 2026-11-03). In US summer time everything is an hour earlier in both UTC and IST. XCME's contracts are out from Sunday afternoon and can be downloaded any time.

## A venue's day

```mermaid
flowchart TB
    A["download --venue MIC"] --> B["normalize --venue MIC"]
    B --> C{"check-state: 0 fail?"}
    C -->|yes| D["load --venue MIC"]
    C -->|no| S["Stop. Read the report"]
```

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini download  --venue XNAS
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini normalize --venue XNAS --reason "daily XNAS"
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini load      --venue XNAS
```

`load` uses every sink in `/root/Securities/conf/sinks/` that delivers the venue. [Scheduling](#scheduling) has the same four steps as one script, `day.sh`.

Do it for each venue, one at a time, in this order: **XNAS, XCME, XCBO, XNSE, XBOM, XIMC**. New contracts get token numbers in the order the venues are normalized, so keep it. A venue that fails stops only its own day; the next venue runs as usual.

- `download` fetches the venue's own source: the Databento live replay for XNAS, XCME and XCBO, the Fyers symbol master for XNSE, XBOM and XIMC. A venue on the `nse` or `mcx` feed has nothing to download: the BOD process places its file.
- `load` pushes only that venue: its `postgres-plugin-<mic>` sink, `mdf-tokenmap` for a Databento venue, and `clickhouse-normal`, which replaces that venue's rows in the day's tables and leaves the other venues' rows alone. Name sinks with `--sink NAME` to push fewer.

Each Databento download prints a line like `36 sent today, newest 2026-11-03 06:55:54Z`.

```mermaid
flowchart LR
    Q{"Download says"} -->|"nothing in the live replay was sent on ... re-send has not happened yet"| W["Too early. Wait, run it again"]
    Q -->|"already has a definition file -- skipping"| K["Already downloaded. Fine"]
    Q -->|"WARNING: OPRA.PILLAR lists new contracts at ~13:00Z (08:00 New York)"| L["XCBO only: too early for today's listings. Run it again later"]
```

To download a venue again, delete its file in `/root/Securities/state/data/YYYYMMDD/<MIC>/` first. Re-running `normalize` is always safe: it keeps every token it has given out. To push an older day again, add `--date-dir YYYYMMDD` to `load`.

## Older days

A day before the first one, or a missed day. Downloads are today only (a live replay), so put the day's definition file, with live instrument ids, in `/root/Securities/state/data/YYYYMMDD/<MIC>/` by hand first. Then preview, and fill:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini normalize --venue XCME --dates=20261030 --reason "missed day" --dry-run
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini normalize --venue XCME --dates=20261030 --reason "missed day"
```

The fill takes a backup first, runs newest first, and ends with a quality gate (check-tokens for that venue, and check-state); if the gate fails, the filled days are on disk but must not be loaded. Never `normalize --date-dir` an older date: it is refused.

## When something fails

```mermaid
flowchart LR
    F{"Error says"} -->|"needs --venue MIC"| V["Name the exchange: --venue XNAS"]
    F -->|"no state head"| I["SETUP.md step 6. Never init-state on a numbering host"]
    F -->|"is a 7.x numbering state"| M["SETUP.md, Upgrade from 7.x: migrate-state"]
    F -->|"another numbering run holds"| L["Wait for it. Do not delete the lock"]
    F -->|"No Databento API key for"| K["Fill conf/keys.ini: key = db-..."]
    F -->|"keys.ini has no sections"| K2["Make conf/keys.ini one line: key = db-..."]
    F -->|"no sink in ... delivers"| S["SETUP.md step 5"]
    F -->|"is not a known key / section"| C["Fix that line of the file it names"]
    F -->|"anything else"| G["Read the newest log in state/logs/"]
```

```sh
ls -t /root/Securities/state/logs | head      # download-XNAS_..., normalize-XNAS_..., load-XNAS_...
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-tokens --venue XNAS
```

Exit status: 0 done, 1 failed (the `error:` line says why), 2 a mistake on the command line.

## Scheduling

Every command is a single process that finishes, so any scheduler that runs it as root will do. The numbering state lives on this host's disk and one numbering run at a time holds its lock, so **every normalize, fill and load runs on this host, one at a time**.

### cron

`/root/Securities/bin/day.sh MIC` is a venue's day as one script, which stops at the first step that fails. Every install puts it in `bin/` with the program. It runs:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini download  --venue "$1"
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini normalize --venue "$1" --reason "daily $1"
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini load      --venue "$1"
```

`crontab -e` as root, type this line, `:wq`:

```cron
05 13 * * 1-5  for v in XNAS XCME XCBO XNSE XBOM XIMC; do /root/Securities/bin/day.sh $v >> /root/Securities/state/logs/cron-$v.log 2>&1; done
```

The crontab is not in `/root/Securities`, so it stays when `install.sh` deletes and reinstalls everything there. A crontab written for 20261214.1 runs `/root/Securities/conf/day.sh`, which the next install deletes: change `conf/day.sh` to `bin/day.sh` in that line. `sudo /root/Securities/healthcheck.sh` says `ok:   cron: ...` once the line is in.

That is 13:05 in the host's time zone: 13:05 UTC on a UTC host, US standard time. One hour earlier in US summer time. The venues run one after another, so no two hold the state at once, and one that fails does not stop the rest.

### HTCondor

8.x ran under HTCondor as an ordinary account. From 20261214.1 the program lives in `/root/Securities` and runs as root, and HTCondor refuses jobs owned by root unless the pool is configured to allow them, so schedule with root's cron as above.
