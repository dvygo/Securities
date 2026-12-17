To: Production Control Group

The pipeline is three stages: download -> normalize -> load. normalize only ever
writes files; everything that reaches a database or MDF goes through `load`.

Everything runs as root. Every command is the one program, with the config and
the keys by full path:

```/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini```

Below, `securities ...` is short for that whole line.

Every run is for one exchange, named with `--venue`: XNAS, XCME, XCBO, XNSE, XBOM,
XIMC. There is no run for all of them at once.

## After every install (20261214.2 and later)

1. Install the release as root: deploy/SETUP.md, steps 1-2. It always goes into
   /root/Securities, and it deletes everything there first: the keys, the
   config, the sinks, the symbol lists, the numbering state and every day's
   files. To keep the keys, config, sinks and symbol lists, save conf/ before
   and copy it back after (deploy/SETUP.md, "Upgrade to a later release").
2. Write the Databento key in `/root/Securities/conf/keys.ini`, one line,
   `key = db-...`, for every Databento venue (no sections). Create the sink files: copy each
   `/root/Securities/conf/sinks/*.ini.example` to the same name without
   `.example` and fill in the credentials. One file per destination:
   `clickhouse-normal`, `postgres-plugin-xcme`, `postgres-plugin-xcbo`,
   `postgres-plugin-xnas`, `mdf-tokenmap`.
3. ```securities init-state --reason "install 20261217.1" --dry-run```
   then the same without `--dry-run`. normalize and load refuse to run until
   this has been done. The tokens start again from the beginning, so every
   client's token list changes.

   A host that keeps the state of an 8.x install points config.ini at it and
   does not run init-state (deploy/SETUP.md, "Upgrade from 8.x"). A host that
   ran 7.x runs
   ```securities migrate-state --reason "upgrade to 20261217.1"``` once instead
   (deploy/SETUP.md, "Upgrade from 7.x").
4. ```sudo /root/Securities/healthcheck.sh``` -- every `todo:` line is a step
   still to do; it must end with `0 FAIL`.

## Every day

For each venue, one at a time, in the order XNAS, XCME, XCBO, XNSE, XBOM, XIMC:

1. ```securities download --venue XNAS```

2. from NSE contract file 'NEW FILE FORMAT.rar', extract entire folder as a
   folder to /{YYYYMMDD}/XNSE/*

   Skip this while config.ini has `[venue.XNSE] feed = fyers` -- step 1's
   `download --venue XNSE` already supplies XNSE. It applies only when XNSE is
   switched back to the NSE file drop (then XNSE has nothing to download).

3. ```securities normalize --venue XNAS --reason "daily"```

   Run it as often as the venue's data arrives. A re-run keeps every token it
   already gave out.

4. ```securities check-state``` -- must end with `0 fail`.

5. ```securities load --venue XNAS```

   Every sink in `/root/Securities/conf/sinks/` that carries the venue, or name
   them with `--sink NAME`.
   `--dry-run` checks every sink file and connects to nothing. A failed sink
   does not stop the others, but the command exits non-zero -- read the
   `error:` line.

All output for the day lands under /root/Securities/state/data/{YYYYMMDD}/TRANSFORM/.

## Filling an older day

For history before a host's first day, or a day that was missed:

1. Put the day's definition file (live instrument ids) in
   state/data/{YYYYMMDD}/{MIC}/ by hand: a download is today's live replay only.
2. ```securities normalize --venue XCME --dates=... --reason "why" --dry-run```
   -- read the preview: per date and venue, where the tokens come from, how
   many are new, and how many exceptions.
3. The same without `--dry-run`. It takes a backup first, fills newest first,
   and ends with a quality gate. If the gate fails, the filled days are on disk
   but must not be loaded until it is resolved.
4. `load` the filled days only if a consumer needs them. A day older than the
   newest live day never replaces the current ClickHouse tables or MDF's map.

Never `normalize --date-dir` an older day -- it is refused on purpose.
India (XBOM, XIMC, XNSE via Fyers) cannot be filled: Fyers serves today only.

## When something refuses

- **"... needs --venue MIC"** -- name the exchange the run is for.
- **"another numbering run holds ... .lock"** -- a normalize/load is already
  running (the message names it). Wait for it; do not delete the lock.
- **"no state head ... run init-state"** -- this host was never initialised.
- **"is a 7.x numbering state ... Run `securities migrate-state`"** -- the host
  was upgraded and not migrated yet.
- **"older than ..., which is already numbered"** -- use `normalize --dates`.
- **"refusing to deliver ... map"** -- that day is not the newest live day;
  MDF would load an old map as current.
- **"... is not a known key"** -- a typo in the file and line it names.
- **check-state / check-tokens FAIL** -- stop and escalate; do not re-run
  blindly.

## Checks

```securities check-state```
```securities check-tokens --venue XNAS --dates=YYYYMMDD,YYYYMMDD```

Reports land in state/reports/. The run log is state/data/_state/runs.jsonl.

## Restoring

Every fill, init-state and migrate-state writes
state/data/_state/backups/<run_id>.tar.gz first (the newest ten are kept). To
restore, from the data directory:

```tar -xzf _state/backups/<run_id>.tar.gz```

then run check-state.
