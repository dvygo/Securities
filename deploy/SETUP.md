# Setup

How to install a release on a host and make it ready: keys, sinks, the numbering state and the schedule. Daily commands are in [RUNBOOK.md](RUNBOOK.md).

**Every install starts from nothing.** `install.sh` deletes `/root/Securities` with everything in it, then installs it again: `conf/` (`keys.ini`, `config.ini`, the sinks, the symbol lists) and `state/` (the numbering state and every day's files) go too. Steps 3 to 8 therefore follow every install, the first and every later one, and the tokens start again from the beginning at `init-state`. To reuse your keys, config, sinks and symbol lists, save `conf/` before you install: [Upgrade to a later release](#upgrade-to-a-later-release).

```mermaid
flowchart TB
    A["Your machine: download the zip and SHA256SUMS, sha256sum -c"] --> S["scp both to the host's /root"]
    S --> B["The host, as root: sha256sum -c, unzip, cd into the folder"]
    B --> C["sudo ./install.sh: deletes /root/Securities, installs from nothing"]
    C --> D["Fill conf/keys.ini"]
    D --> E["Create the sinks you deliver to"]
    E --> F{"Keep the state of a 7.x or 8.x install?"}
    F -->|no| G["init-state"]
    F -->|8.x| J["Upgrade from 8.x"]
    F -->|7.x| H["migrate-state (Upgrade from 7.x)"]
    G --> I["check-state, load --venue MIC --dry-run"]
    H --> I
    J --> I
    I --> K["root's cron runs bin/day.sh"]
    K --> L["healthcheck.sh: 0 todo, 0 FAIL"]
```

## 1. The host

Ubuntu 22.04 on x86_64, with `tzdata` (in every stock install) and `unzip` (`apt-get install unzip` when the command is not found). Nothing else: securities is one program and the libraries it ships with. No Docker, no Python. It needs outbound HTTPS to `public.fyers.in` (India) and Databento's live gateways, TCP 13000 (US).

It is installed by root, into `/root/Securities`, and root runs it. There is no other directory and no other account.

## 2. Install

The host never downloads the release: the release repository is private, and the host needs no GitHub access. You download the zip on your own machine, copy it to the host, and run `install.sh` there as root.

**On your machine**, signed in to GitHub with access to `deshik-ux/securities`:

1. Open the [release page](https://github.com/deshik-ux/securities/releases/tag/v20261216.1) and, under **Assets**, download `Securities_20261216.1.zip` and `SHA256SUMS`. Or, with `gh`:

   ```sh
   gh release download v20261216.1 -R deshik-ux/securities -p Securities_20261216.1.zip -p SHA256SUMS
   ```

2. In the folder the two files are in, check the zip:

   ```sh
   sha256sum -c SHA256SUMS --ignore-missing
   ```

   It must print `Securities_20261216.1.zip: OK`.

3. Copy both files into the host's `/root`. For the host 192.168.1.150:

   ```sh
   scp Securities_20261216.1.zip SHA256SUMS root@192.168.1.150:/root/
   ```

   For 192.168.1.131, write `root@192.168.1.131:/root/` instead.

**On the host, as root** (`ssh root@192.168.1.150`, or `sudo -i` from your own account):

4. Check the copy:

   ```sh
   cd /root
   sha256sum -c SHA256SUMS --ignore-missing
   ```

   It must print `Securities_20261216.1.zip: OK` again.

5. Unzip it and run the installer:

   ```sh
   cd /root
   unzip Securities_20261216.1.zip
   cd Securities_20261216.1
   sudo ./install.sh
   ```

   If `unzip` asks `replace ...?`, the folder is there from an earlier try: type `A` (all).

The zip holds one folder, `Securities_20261216.1/`, and `install.sh` is in it. Unzip it anywhere outside `/root/Securities` (`/root`, as above), go into the folder and run `sudo ./install.sh` there. It takes no arguments.

**`install.sh` deletes `/root/Securities` first, every time, with everything in it.** Then it installs the release into a new `/root/Securities`, with `conf/` written from the templates and `state/` empty. It touches nothing outside `/root/Securities`: no `ldconfig`, nothing in `/usr`, and root's crontab stays as it is.

Before it deletes anything it checks the folder it runs from and the host. It stops, prints `*** Nothing was changed.` and exits 1 when:

- it is not run as root, or is given an argument;
- the folder it runs from is inside `/root/Securities`;
- the host has no tz database (`apt-get install tzdata`);
- a library the program needs does not resolve from the folder's own `lib/`, or the program does not run on this host;
- securities or `bin/day.sh` is running from `/root/Securities`, or a run holds the numbering lock. Install after the day's run.

It prints an `ok:` line for each step, then runs the health check ([step 8](#8-schedule-then-the-health-check)), whose `todo:` lines are what is left to do. A first install on a new host prints:

```text
ok:   this folder: securities 20261216.1, 7 libraries in lib/, runs on this host
ok:   no old /root/Securities to delete
ok:   installed securities 20261216.1 in /root/Securities: 70 files, conf/ from the templates, state/ empty

ok:   version: securities 20261216.1 (...)
ok:   libraries: 7 from /root/Securities/lib, the rest from glibc 2.35
ok:   files: bin/ 0755, lib/ 0644, conf/keys.ini 0600, all root
todo: keys: conf/keys.ini has no key yet; ...
todo: sinks: none in conf/sinks/, so load delivers nothing; ...
todo: state: no numbering state in /root/Securities/state/data, so normalize and load refuse to run; ...
todo: cron: nothing in root's crontab runs /root/Securities/bin/day.sh (deploy/RUNBOOK.md, Scheduling)
ok:   disk: 76 GB free for /root/Securities (88M used)
healthcheck: 4 ok, 4 todo, 0 FAIL
```

On a host that had an install, the second line names what was deleted instead, for example `ok:   deleted the old /root/Securities (securities 20261214.1: 105 files, 88M)`.

| Path | What | Mode |
|------|------|------|
| `/root/Securities/bin/securities` | the program; it finds its libraries in `/root/Securities/lib` by itself | 0755 |
| `/root/Securities/bin/day.sh` | one venue's day: download, normalize, check-state, load ([RUNBOOK.md](RUNBOOK.md#scheduling)) | 0755 |
| `/root/Securities/lib/` | every library the program needs beyond glibc: DuckDB, OpenSSL, zlib, zstd, libstdc++, libgcc_s | 0644 |
| `/root/Securities/share/` | the config, keys, sink and symbol templates; the basket definitions | |
| `/root/Securities/conf/` | your configuration, written from the templates by every install | `keys.ini` 0600 |
| `/root/Securities/state/` | everything the program writes; empty after every install | |
| `/root/Securities/healthcheck.sh` | the checks `install.sh` ends with ([step 8](#8-schedule-then-the-health-check)) | 0755 |

Every command takes the config and keys by full path:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini --version
```

## 3. Databento key

`vim /root/Securities/conf/keys.ini`, write the key after `key =`, `:wq`:

```ini
key = db-...
```

One line and one key, used for every Databento venue (XNAS, XCBO, XCME). There are no sections. Whether it is a production or a development key is up to you: the key in the file is the key used. Only `download` reads it; the India venues (Fyers) need no key. `install.sh` wrote it from the empty template, 0600, so after every install the key is written again, or copied back from a saved `conf/` ([Upgrade to a later release](#upgrade-to-a-later-release)).

A `keys.ini` from 20261214.2 or earlier, with a `[databento]` section and a line per venue, is refused with the file and line, and so is any other section or key. Replace its content with the one `key =` line.

## 4. What to download

`/root/Securities/conf/symbols/<MIC>.txt` is what each US download asks Databento for: 36 XNAS stocks; SPY, SPX and SPXW options on XCBO; the XCME roots. One symbol per line. To take every instrument of a venue, empty its `symbols =` in `/root/Securities/conf/config.ini`.

`config.ini` needs no other change: its paths are already `/root/Securities/...`, and its venue ids are the ones every existing host numbers under. Every key it accepts is in the file, with what it means.

## 5. Sinks

`load --venue MIC` delivers that venue through the `<name>.ini` files in `/root/Securities/conf/sinks/` that carry it: `clickhouse-normal` for every venue, `postgres-plugin-<mic>` for its own market, `mdf-tokenmap` for a Databento venue. Copy the templates you need and fill them in:

```sh
cd /root/Securities/conf/sinks
cp postgres-plugin-xnas.ini.example postgres-plugin-xnas.ini
cp postgres-plugin-xcme.ini.example postgres-plugin-xcme.ini
cp postgres-plugin-xcbo.ini.example postgres-plugin-xcbo.ini
cp mdf-tokenmap.ini.example mdf-tokenmap.ini
chmod 600 *.ini
```

| Sink | Delivers | Set |
|------|----------|-----|
| `postgres-plugin-<mic>` | that market's rows to the legacy symbol master, upserted on `(token, trade_date)` | `database_url`, `schema`, `table`; `venue_id` must equal `config.ini`'s |
| `mdf-tokenmap` | `tokenmap.<MIC>.bin` for MDF | `dir`: empty = the day's tree; the absolute path of MDF's `config/cpp-vendor-databento/` to deliver in place |
| `clickhouse-normal` | every venue, every column: `contracts_YYYYMMDD`, `baskets_YYYYMMDD`, `contracts`, `baskets` | `host`, `port` (HTTP), `database`, `username`, `password`, `secure` (0/1) |

A key a sink type does not know is an error, so a typo is caught on the first `load --dry-run`. `clickhouse-normal` replaces only the loaded venue's rows in the day's tables, so loading the venues one by one builds the whole day.

## 6. Numbering state

`normalize` and `load` refuse to run without it: `/root/Securities/state/data/_state/`. `install.sh` deletes it with the rest of `/root/Securities`, so after every install create it again:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --dry-run --reason "install 20261216.1"
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --reason "install 20261216.1"
```

The tokens start again from the beginning: a contract can get a different token than it had before the install, and the next `load` delivers the new ones.

- **A host that ran 8.x** can keep numbering its 8.x state instead: [Upgrade from 8.x](#upgrade-from-8x).
- **A host that ran 7.x** can migrate its 7.x state instead: [Upgrade from 7.x](#upgrade-from-7x).

`init-state` refuses if a state exists. Between installs, never delete the state to run it again: that restarts the tokens.

## 7. Check

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
```

It must end with `0 fail`. Then, for each venue (XNAS XCME XCBO XNSE XBOM XIMC), a dry-run load reads the sinks and connects to nothing:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini load --venue XNAS --dry-run
```

## 8. Schedule, then the health check

Root's cron runs `/root/Securities/bin/day.sh` once per venue: [RUNBOOK.md](RUNBOOK.md#scheduling). The crontab is not in `/root/Securities`, so `install.sh` leaves it alone and the line stays from one install to the next.

Then, and whenever you want to know how the host stands:

```sh
sudo /root/Securities/healthcheck.sh
```

It runs the same checks `install.sh` ended with, one line each:

| Check | `ok:` when | otherwise |
|-------|------------|-----------|
| version | `bin/securities --version` names the installed `VERSION` | FAIL |
| libraries | every library comes from `/root/Securities/lib` or glibc | FAIL |
| files | `bin/securities`, `bin/day.sh` and `healthcheck.sh` 0755, `lib/*` 0644, `conf/keys.ini` 0600, all root's; `conf/config.ini` exists | FAIL |
| keys | `conf/keys.ini` holds `key = db-...` | todo: step 3 while the key is empty; FAIL when the file is not one `key =` line |
| sinks | `conf/sinks/` holds at least one `<name>.ini` | todo: step 5 |
| state | `check-state` ends with `0 fail`; the line names the number of days and the latest | todo: step 6 when there is no state; FAIL when a check fails |
| cron | a line in root's crontab runs `bin/day.sh` | todo: this step |
| disk | at least 1 GB free for `/root/Securities` | FAIL |

It ends with `healthcheck: N ok, N todo, N FAIL` and exits 1 when a check FAILs. A host that is ready reads `healthcheck: 8 ok, 0 todo, 0 FAIL`. Besides `--version` it runs only `check-state`, which takes no lock and rewrites nothing but its own report in `state/reports/`.

## Upgrade to a later release

A later release installs like the first, and steps 3 to 8 follow it again: `install.sh` deletes `/root/Securities` and starts from nothing, the numbering state included. Install after the day's run; it refuses while a run is going.

Read the new release's CHANGELOG first: a change to `config.ini` or `keys.ini` is listed there, and the saved files need the same change. From 20261214.2 or earlier to 20261214.3 or later, the saved `keys.ini` has a line per venue under `[databento]`: replace its content with the one line `key = db-...` (step 3) before anything else, because every command that is given `--keys` refuses the old file.

From 20261214.3 to 20261216.1 (for a later release, the same steps with its version):

1. **On your machine:** download, check and copy the zip: [step 2](#2-install), points 1 to 3.
2. **On the host, as root:** save `conf/`, which holds your key, config, sinks and symbol lists:

   ```sh
   rm -rf /root/securities-conf-saved
   cp -a /root/Securities/conf /root/securities-conf-saved
   ```

3. Check the copy, unzip it and install: [step 2](#2-install), points 4 and 5.
4. Copy `conf/` back:

   ```sh
   cp -a /root/securities-conf-saved/. /root/Securities/conf/
   chmod 600 /root/Securities/conf/keys.ini
   ```

5. Create the numbering state again (step 6). The tokens start again from the beginning:

   ```sh
   /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --reason "install 20261216.1"
   ```

   Skip this on a host whose `config.ini` keeps its state outside `/root/Securities`, an 8.x or 7.x tree (below), such as `/home/ubuntu/BOD/state` on 192.168.1.150: `install.sh` never touches that tree, the saved `config.ini` points at it again, and `init-state` refuses there because a state exists. `grep data_dir /root/Securities/conf/config.ini` shows which: `/root/Securities/state/data` is the state the install deleted.
6. Check:

   ```sh
   /root/Securities/healthcheck.sh
   ```

   It must end with `0 FAIL`.

## Upgrade from 8.x

8.x installed into a directory you chose (`/home/ubuntu/BOD` on the hosts that run 8.1.0, `/opt/securities` for 8.0.0) and ran as that directory's account, with the program at `bin/premarket`. 20261216.1 installs beside it into `/root/Securities` and leaves the 8.x directory alone. The numbering state is the same v8: no migration, and nothing is renumbered. Once, after the day's run and never between its steps. The steps below use `/home/ubuntu/BOD` as the 8.x directory; write yours in its place.

1. **Install 20261216.1** as in step 2.
2. **Stop the 8.x schedule.** `crontab -u ubuntu -e`, put `#` in front of every line that runs `bin/premarket`, `:wq`. Two installs must never number the same state.
3. **Key, symbols and sinks.** The 8.x `keys.ini` has a `[databento]` line per venue; 20261216.1 takes one line, `key = db-...`, for all of them. `vim /root/Securities/conf/keys.ini`, write the key after `key =`, `:wq`. The symbol lists and the sinks carry over as they are:

   ```sh
   cp /home/ubuntu/BOD/conf/symbols/*.txt /root/Securities/conf/symbols/
   cp /home/ubuntu/BOD/conf/sinks/*.ini /root/Securities/conf/sinks/
   chmod 600 /root/Securities/conf/sinks/*.ini
   ```

4. **config.ini.** The state stays where 8.x kept it. Print the four state paths of the 8.x file:

   ```sh
   grep -E '^(data|contracts|logs|reports)_dir' /home/ubuntu/BOD/conf/config.ini
   ```

   `vim /root/Securities/conf/config.ini` and, in `[paths]`, replace its four `/root/Securities/state/...` lines with the four lines printed above, as they are. Leave `baskets_dir` and `sinks_dir` as `install.sh` wrote them. Carry over any other change you made to the 8.x `config.ini` (a disabled venue, a different `feed`), then `:wq`. The `[premarket]` section keeps that name.
5. **Check:** `check-state` as in step 7 must end with `0 fail`. Do not run `init-state` on this host: its state is the 8.x tree.
6. **Schedule.** `crontab -e` as root and add the lines from [RUNBOOK.md](RUNBOOK.md#scheduling).

Every later install writes `conf/` from the templates again, which points `[paths]` back at `/root/Securities/state`. Copy the saved `conf/` back after it ([Upgrade to a later release](#upgrade-to-a-later-release)), or redo steps 3 and 4, before the next run.

## Upgrade from 7.x

Once per host, after the day's run and never between its steps. 20261216.1 continues the same tokens from the same data tree: nothing is renumbered.

1. **Install the release** (step 2). The 7.x install stays where it is until you remove it.
2. **config.ini.** `vim /root/Securities/conf/config.ini` and carry over from the 7.x file:
   - `[paths]`: point at the 7.x tree, by absolute path. A `dockerup.sh` host kept it in `state/` beside `dockerup.sh` (`SECURITIES_STATE_DIR`): `data_dir = <state>/data`, `contracts_dir = <state>/contracts`, `logs_dir = <state>/logs`, `reports_dir = <state>/qat`.
   - each `[EXCHANGE:<MIC>]` becomes `[venue.<MIC>]` with the same `feed`, `enabled` and **`venue_id`** (a different id is refused), and for Databento venues `dataset` and `stype_in`. `symbols` is new: the absolute path of the list that 7.x took as `--symbols-file`. `schema`, `stype_in_all_symbols`, `all_symbols_default` and `hist_*` are gone; leave them out.
   - `[baskets] enabled` and `[fyers]` (`base_url`, `user_agent`, `timeout_sec`, `retries`, `retry_delay_sec`) carry over as they are. `[databento]` (`live_*`, `max_maps`) and `[postgres]` are gone, and so are `bin_dir` and the relative paths of 7.x's `[paths]`.
3. **keys.ini.** One line, `key = db-...`, for every Databento venue. 7.x's `[production]` and `[development]` sections, its `key_XNAS`-style names and `DATABENTO_ENV` are gone. `vim /root/Securities/conf/keys.ini`, write the key after `key =`, `:wq`.
4. **Sinks.** Copy each 7.x `<name>.ini` into `/root/Securities/conf/sinks/`. Remove `tcp_port`; write `secure` as `0` or `1`. Anything that came from a `PREMARKET_SINK_<NAME>_<KEY>` variable goes into the file: the program reads no environment.
5. **Migrate the state.** It takes a backup first, rewrites the head, every venue header and every `_sequence.json` as v8, and verifies that no token, free list or snapshot changed:

   ```sh
   /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini migrate-state --dry-run --reason "upgrade to 20261216.1"
   /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini migrate-state --reason "upgrade to 20261216.1"
   /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
   ```

   `check-state` must end with `0 fail`.
6. **Scheduling.** Replace the 7.x cron lines with root's ([RUNBOOK.md](RUNBOOK.md#scheduling)). From the next run on, `normalize` carries every venue on from the state as 7.x left it.

As with 8.x, every later install writes `conf/` from the templates again: copy the saved `conf/` back after it ([Upgrade to a later release](#upgrade-to-a-later-release)). The migrated tree is outside `/root/Securities`, so no install deletes it, and it is not migrated a second time.

## Roll back

**To an earlier release:** run that release's installer as its own setup guide says. 20261214.2 and later delete everything and start over, like a first install. Up to 20261214.2, `keys.ini` is a `[databento]` section with a line per venue (`XNAS = db-...`, `XCBO = db-...`, `XCME = db-...`; the same key on each line works). 20261214.1 (a `.tar.gz`) keeps `conf/` and `state/` as they are but replaces `bin/`, and `bin/day.sh` goes with it; copy that back before the next scheduled run:

```sh
cp /root/Securities_20261216.1/bin/day.sh /root/Securities/bin/day.sh
chmod 755 /root/Securities/bin/day.sh
```

**To 8.x**, on a host that came from 8.x: comment out root's cron lines (`crontab -e`) and take the `#` off the 8.x account's. Days numbered since the upgrade are in the same tree, written by root, so first hand back each of the four directories that step 4 of the upgrade printed, for example:

```sh
chown -R ubuntu:ubuntu /home/ubuntu/BOD/state/data
```

**To 7.x**, only before 8.x or later has numbered a day: restore the backup `migrate-state` took, from the data directory, and point the 7.x cron lines back:

```sh
cd /root/Securities/state/data          # your data_dir
ls -t _state/backups/ | head -3         # the *-migrate-*.tar.gz one
tar -xzf _state/backups/<run_id>.tar.gz
```

Once a day has been numbered as v8, 7.x refuses the headers. Fix forward instead.

## Where things are

| Path | What |
|------|------|
| `/root/Securities/bin/securities` | the program |
| `/root/Securities/bin/day.sh` | one venue's day, for root's cron |
| `/root/Securities/lib/` | its libraries |
| `/root/Securities/share/` | templates, baskets; `VERSION`, `BUILD_SHA`, `THIRD_PARTY_NOTICES.txt` beside it |
| `/root/Securities/healthcheck.sh` | the checks: `sudo /root/Securities/healthcheck.sh` |
| `/root/Securities/conf/config.ini` | venues, paths, Fyers settings |
| `/root/Securities/conf/keys.ini` | the Databento key, one line `key = db-...` (0600) |
| `/root/Securities/conf/sinks/<name>.ini` | one per delivery; `load --venue MIC` uses every one that carries the venue |
| `/root/Securities/conf/symbols/<MIC>.txt` | what each US download asks for |
| `/root/Securities/state/data/YYYYMMDD/` | downloads, `TRANSFORM/normalized/`, `TRANSFORM/plugin/`, `TRANSFORM/manifests/` |
| `/root/Securities/state/data/_state/` | the numbering state: back it up; between installs, never delete it |
| `/root/Securities/state/contracts/YYYYMMDD/` | basket contracts |
| `/root/Securities/state/logs/` | one log per run |
| `/root/Securities/state/reports/` | the latest check-tokens, check-lineage and check-state reports |

Every install deletes and recreates all of these. (The `state/` rows are where a new install keeps them; a host upgraded from 8.x or 7.x keeps them where `[paths]` in `config.ini` says, and no install touches them there.)

## Security

`keys.ini` and the sink files hold credentials: keep them 0600 and never copy them into a repository. The program reads them from the paths you give it and from nowhere else; it reads no environment variable. `/root/securities-conf-saved` holds the same credentials: keep it in `/root`, which only root can read.

The program uses the OpenSSL, zlib and zstd in `/root/Securities/lib`, not the host's: an Ubuntu security update to those reaches it with the next release, not with `apt upgrade`.
