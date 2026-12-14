# Setup

One time per host: install a release, give it its keys and sinks, and create (or migrate) the numbering state. Daily commands are in [RUNBOOK.md](RUNBOOK.md).

```mermaid
flowchart TB
    A["Download the release and SHA256SUMS"] --> B["sha256sum -c, tar -xzf"]
    B --> C["install.sh, as root"]
    C --> D["Fill conf/keys.ini"]
    D --> E["Create the sinks you deliver to"]
    E --> F{"This host ran 7.x or 8.x?"}
    F -->|no| G["init-state"]
    F -->|8.x| J["Upgrade from 8.x"]
    F -->|7.x| H["migrate-state (Upgrade from 7.x)"]
    G --> I["check-state, load --venue MIC --dry-run"]
    H --> I
    J --> I
```

## 1. The host

Ubuntu 22.04 on x86_64, with `tzdata` (in every stock install). Nothing else: securities is one program and the libraries it ships with. No Docker, no Python. It needs outbound HTTPS to `public.fyers.in` (India) and Databento's live gateways, TCP 13000 (US).

It is installed by root, into `/root/Securities`, and root runs it. There is no other directory and no other account.

## 2. Install

Log in as root (`sudo -i` from your own account), then download `securities_20261214.1_ubuntu22.04_amd64.tar.gz` and `SHA256SUMS` from the [release page](https://github.com/deshik-ux/securities/releases/tag/v20261214.1) into `/root`. With `gh`:

```sh
cd /root
gh release download v20261214.1 -R deshik-ux/securities -p 'securities_20261214.1_ubuntu22.04_amd64.tar.gz' -p SHA256SUMS
```

Then:

```sh
cd /root
sha256sum -c SHA256SUMS --ignore-missing        # must say OK
tar -xzf securities_20261214.1_ubuntu22.04_amd64.tar.gz
securities_20261214.1_ubuntu22.04_amd64/install.sh
```

`install.sh` takes no arguments. It fails loudly, and changes nothing, when it is not run as root, when `/root/Securities` holds something other than a securities install, or while a securities run holds the numbering lock. It writes nothing outside `/root/Securities`: no `ldconfig`, nothing in `/usr`.

| Path | What | Mode |
|------|------|------|
| `/root/Securities/bin/securities` | the program; it finds its libraries in `/root/Securities/lib` by itself | 0755 |
| `/root/Securities/lib/` | every library the program needs beyond glibc: DuckDB, OpenSSL, zlib, zstd, libstdc++, libgcc_s | 0644 |
| `/root/Securities/share/` | the config, keys, sink and symbol templates; the basket definitions | |
| `/root/Securities/conf/` | your configuration; created once, never overwritten | `keys.ini` 0600 |
| `/root/Securities/state/` | everything the program writes | |

Every command takes the config and keys by full path:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini --version
```

## 3. Databento keys

`vim /root/Securities/conf/keys.ini`, type the keys, `:wq`:

```ini
[databento]
XNAS = db-...
XCBO = db-...
XCME = db-...
```

Only `download` reads it, and only the key of the venue it downloads. The India venues (Fyers) need no key. install.sh made it 0600.

## 4. What to download

`/root/Securities/conf/symbols/<MIC>.txt` is what each US download asks Databento for: 36 XNAS stocks; SPY, SPX and SPXW options on XCBO; the XCME roots. One symbol per line. To take every instrument of a venue, empty its `symbols =` in `/root/Securities/conf/config.ini`.

`config.ini` needs no other change on a new host: its paths are already `/root/Securities/...`, and its venue ids are the ones every existing host numbers under. Every key it accepts is in the file, with what it means.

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

`normalize` and `load` refuse to run without it: `/root/Securities/state/data/_state/`.

- **A new host** creates it once:

  ```sh
  /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --dry-run --reason "first run on this host"
  /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini init-state --reason "first run on this host"
  ```

- **A host that ran 8.x** keeps its state where it is: [Upgrade from 8.x](#upgrade-from-8x).
- **A host that ran 7.x** keeps its state and migrates it: [Upgrade from 7.x](#upgrade-from-7x).

Never run `init-state` on a host that already numbers: it restarts the tokens. It refuses if a state exists.

## 7. Check

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
```

It must end with `0 fail`. Then, for each venue (XNAS XCME XCBO XNSE XBOM XIMC), a dry-run load reads the sinks and connects to nothing:

```sh
/root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini load --venue XNAS --dry-run
```

## Upgrade to a later release

The same three commands as in step 2, with the newer tarball. `bin/`, `lib/` and `share/` are replaced; `conf/` and `state/` are left as they are. Run it after the day's run: it refuses while a run holds the numbering lock.

## Upgrade from 8.x

8.x installed into a directory you chose (`/home/ubuntu/BOD` on the hosts that run 8.1.0, `/opt/securities` for 8.0.0) and ran as that directory's account, with the program at `bin/premarket`. 20261214.1 installs beside it into `/root/Securities` and leaves the 8.x directory alone. The numbering state is the same v8: no migration, and nothing is renumbered. Once, after the day's run and never between its steps. The steps below use `/home/ubuntu/BOD` as the 8.x directory; write yours in its place.

1. **Install 20261214.1** as in step 2.
2. **Stop the 8.x schedule.** `crontab -u ubuntu -e`, put `#` in front of every line that runs `bin/premarket`, `:wq`. Two installs must never number the same state.
3. **Keys, symbols and sinks** carry over as they are:

   ```sh
   cp /home/ubuntu/BOD/conf/keys.ini /root/Securities/conf/keys.ini
   chmod 600 /root/Securities/conf/keys.ini
   cp /home/ubuntu/BOD/conf/symbols/*.txt /root/Securities/conf/symbols/
   cp /home/ubuntu/BOD/conf/sinks/*.ini /root/Securities/conf/sinks/
   chmod 600 /root/Securities/conf/sinks/*.ini
   ```

4. **config.ini.** The state stays where 8.x kept it. Print the four state paths of the 8.x file:

   ```sh
   grep -E '^(data|contracts|logs|reports)_dir' /home/ubuntu/BOD/conf/config.ini
   ```

   `vim /root/Securities/conf/config.ini` and, in `[paths]`, replace its four `/root/Securities/state/...` lines with the four lines printed above, as they are. Leave `baskets_dir` and `sinks_dir` as install.sh wrote them. Carry over any other change you made to the 8.x `config.ini` (a disabled venue, a different `feed`), then `:wq`. The `[premarket]` section keeps that name.
5. **Check:** `check-state` as in step 7 must end with `0 fail`.
6. **Schedule.** `crontab -e` as root and add the lines from [RUNBOOK.md](RUNBOOK.md#scheduling).

## Upgrade from 7.x

Once per host, after the day's run and never between its steps. 20261214.1 continues the same tokens from the same data tree: nothing is renumbered.

1. **Install the release** (step 2). The 7.x install stays where it is until you remove it.
2. **config.ini.** `vim /root/Securities/conf/config.ini` and carry over from the 7.x file:
   - `[paths]`: point at the 7.x tree, by absolute path. A `dockerup.sh` host kept it in `state/` beside `dockerup.sh` (`SECURITIES_STATE_DIR`): `data_dir = <state>/data`, `contracts_dir = <state>/contracts`, `logs_dir = <state>/logs`, `reports_dir = <state>/qat`.
   - each `[EXCHANGE:<MIC>]` becomes `[venue.<MIC>]` with the same `feed`, `enabled` and **`venue_id`** (a different id is refused), and for Databento venues `dataset` and `stype_in`. `symbols` is new: the absolute path of the list that 7.x took as `--symbols-file`. `schema`, `stype_in_all_symbols`, `all_symbols_default` and `hist_*` are gone; leave them out.
   - `[baskets] enabled` and `[fyers]` (`base_url`, `user_agent`, `timeout_sec`, `retries`, `retry_delay_sec`) carry over as they are. `[databento]` (`live_*`, `max_maps`) and `[postgres]` are gone, and so are `bin_dir` and the relative paths of 7.x's `[paths]`.
3. **keys.ini.** `[production]` `key_XNAS = db-...` becomes `[databento]` `XNAS = db-...`, and so on. `[development]` and `DATABENTO_ENV` are gone: a host has one key per venue. `vim /root/Securities/conf/keys.ini`, type the three keys from the 7.x file in the new form, `:wq`.
4. **Sinks.** Copy each 7.x `<name>.ini` into `/root/Securities/conf/sinks/`. Remove `tcp_port`; write `secure` as `0` or `1`. Anything that came from a `PREMARKET_SINK_<NAME>_<KEY>` variable goes into the file: the program reads no environment.
5. **Migrate the state.** It takes a backup first, rewrites the head, every venue header and every `_sequence.json` as v8, and verifies that no token, free list or snapshot changed:

   ```sh
   /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini migrate-state --dry-run --reason "upgrade to 20261214.1"
   /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini migrate-state --reason "upgrade to 20261214.1"
   /root/Securities/bin/securities --config=/root/Securities/conf/config.ini --keys=/root/Securities/conf/keys.ini check-state
   ```

   `check-state` must end with `0 fail`.
6. **Scheduling.** Replace the 7.x cron lines with root's ([RUNBOOK.md](RUNBOOK.md#scheduling)). From the next run on, `normalize` carries every venue on from the state as 7.x left it.

## Roll back

**To an earlier release, back to 20261214.1:** run that release's `install.sh` the same way. `conf/` and `state/` stay.

**To 8.x**, on a host that came from 8.x: comment out root's cron lines (`crontab -e`) and take the `#` off the 8.x account's. Days that 20261214.1 numbered are in the same tree, written by root, so first hand back each of the four directories that step 4 of the upgrade printed, for example:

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
| `/root/Securities/lib/` | its libraries |
| `/root/Securities/share/` | templates, baskets; `VERSION`, `BUILD_SHA`, `THIRD_PARTY_NOTICES.txt` beside it |
| `/root/Securities/conf/config.ini` | venues, paths, Fyers settings |
| `/root/Securities/conf/keys.ini` | Databento keys (0600) |
| `/root/Securities/conf/sinks/<name>.ini` | one per delivery; `load --venue MIC` uses every one that carries the venue |
| `/root/Securities/conf/symbols/<MIC>.txt` | what each US download asks for |
| `/root/Securities/state/data/YYYYMMDD/` | downloads, `TRANSFORM/normalized/`, `TRANSFORM/plugin/`, `TRANSFORM/manifests/` |
| `/root/Securities/state/data/_state/` | the numbering state: back it up, never delete it |
| `/root/Securities/state/contracts/YYYYMMDD/` | basket contracts |
| `/root/Securities/state/logs/` | one log per run |
| `/root/Securities/state/reports/` | the latest check-tokens, check-lineage and check-state reports |

(The `state/` rows are where a new install keeps them; a host upgraded from 8.x keeps them where `[paths]` in `config.ini` says.)

## Security

`keys.ini` and the sink files hold credentials: keep them 0600 and never copy them into a repository. The program reads them from the paths you give it and from nowhere else; it reads no environment variable.

The program uses the OpenSSL, zlib and zstd in `/root/Securities/lib`, not the host's: an Ubuntu security update to those reaches it with the next release, not with `apt upgrade`.
