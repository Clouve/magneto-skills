# Configuration

## File format

`/etc/odoo/odoo.conf` is a standard INI file with a single `[options]` section. The entrypoint generates this file fresh on every pod start from environment variables.

## Precedence (highest → lowest)

`tools/config.py` uses a `ChainMap` in this order:

1. **Runtime** (`_runtime_options`) — computed post-load (e.g. deduped `log_handler`, `init` dict)
2. **CLI** (`_cli_options`) — flags passed directly to `odoo` or `odoo-bin`
3. **Env** (`_env_options`) — `PG*` variables and `ODOO_`-prefixed vars (e.g. `PGHOST` → `db_host`, `PGPASSWORD` → `db_password`, `ODOO_RC` → config file path)
4. **File** (`_file_options`) — values from `odoo.conf`
5. **Default** (`_default_options`) — compiled-in defaults

## Key operator options

### Database

| Option (conf key) | CLI flag | Env var | Default | Notes |
|---|---|---|---|---|
| `db_host` | `--db_host` | `PGHOST` | `''` | |
| `db_port` | `--db_port` | `PGPORT` | `None` | |
| `db_user` | `-r`/`--db_user` | `PGUSER` | `''` | |
| `db_password` | `-w`/`--db_password` | `PGPASSWORD` | `''` | |
| `db_name` | `-d`/`--database` | `PGDATABASE` | `[]` | |
| `db_maxconn` | `--db_maxconn` | — | `64` | Max physical PG connections |

### Security

| Option | CLI flag | Default | Notes |
|---|---|---|---|
| `admin_passwd` | **none** (file-only) | `'admin'` | Protects DB manager. **File-only**: no `--admin-passwd` CLI flag exists. Declared as `FileOnlyOption` in `config.py`. The entrypoint templates `ODOO_MASTER_PASSWORD` → this key; if unset, a random password is generated. At runtime Odoo hashes it with `pbkdf2_sha512`. |
| `list_db` | `--no-database-list` | `True` | `list_db = False` locks the database manager and the database list. Clouve's Odoo image writes it at every start, with a `dbfilter` for the deployment's database (see [security.md](security.md#list_dbfalse--the-real-kill-switch)). `odoo db` turns it back on for itself, so backups and restores work. |

### Web & proxy

| Option | CLI flag | Default | Notes |
|---|---|---|---|
| `dbfilter` | `--db-filter` | `''` | Regex to select DB from request host/domain. Supports `%h` (full host) and `%d` (domain without TLD). |
| `proxy_mode` | `--proxy-mode` | `False` | Must be `True` when Odoo sits behind a reverse proxy: Odoo then takes the address, the scheme and the visitor's address from the `X-Forwarded-*` headers. Clouve's Odoo image writes it at every start from release 5.0.4. On an older image, set it as in [harden-db-manager.md](../playbooks/harden-db-manager.md), step 4: Odoo doesn't start with a key that is in the file twice. |
| `http_port` | `-p`/`--http-port` | `8069` | |

### Data & addons

| Option | CLI flag | Default |
|---|---|---|
| `data_dir` | `-D`/`--data-dir` | Platform-computed; on Linux: `/var/lib/Odoo` (product name). This image pins it to `/var/lib/odoo` via `ODOO_DATA_DIR` in `entrypoint.sh`. |
| `addons_path` | `--addons-path` | `[]` (built from scan) |

`addons_path` validation (`_check_addons_path`, run every time Odoo reads the config): a plain path that is missing, or holds no module (no subfolder with `__init__.py` and `__manifest__.py`), is dropped with a WARNING ("no such directory" / "invalid addons directory ... skipped"). An entry with glob characters is expanded with `glob.glob()`, and matches that hold no module are dropped without a word. Either way Odoo starts: if a custom path disappears between restarts, the module simply vanishes from the addons list.

### Workers & limits

| Option | CLI flag | Default |
|---|---|---|
| `workers` | `--workers` | `0` (threaded mode) |
| `limit_memory_soft` | `--limit-memory-soft` | `2048 MiB` |
| `limit_memory_hard` | `--limit-memory-hard` | `2560 MiB` |
| `limit_time_cpu` | `--limit-time-cpu` | `60 s` |
| `limit_time_real` | `--limit-time-real` | `120 s` |
| `max_cron_threads` | `--max-cron-threads` | `2` |

### Logging

| Option | CLI flag | Default | Notes |
|---|---|---|---|
| `log_level` | `--log-level` | `info` | Preset; choices: `info`, `debug`, `debug_sql`, `debug_rpc`, `debug_rpc_answer`, `warn`, `error`, `critical` |
| `logfile` | `--logfile` | `''` | Write to file; **mutually exclusive with `syslog`** |
| `syslog` | `--syslog` | `False` | Send to syslog; **mutually exclusive with `logfile`** |
| `log_handler` | `--log-handler` | `[':INFO']` | Per-module overrides (repeatable); see `observability.md` |

### Demo data

`with_demo` / `--without-demo` (default `False` = no demo). Set `with_demo = False` in conf or pass `--without-demo` to suppress demo data in new databases.

## CLI-only options (ignored in conf file)

These options have `file_loadable=False` and are **never read from `odoo.conf`**:

- `-i`/`--init MODULE,...` — install module(s) on startup
- `-u`/`--update MODULE,...` — update module(s) on startup
- `--stop-after-init` — exit after module install/update

Pass them directly on the command line alongside `-c /etc/odoo/odoo.conf` when needed.

## This image's conf template

The entrypoint (`entrypoint.sh`) writes `/etc/odoo/odoo.conf` on every start:

```ini
[options]
db_host = <ODOO_DB_HOST>
db_port = <DB_PORT>
db_user = <ODOO_DB_USER>
db_password = <ODOO_DB_PASSWORD>
data_dir = /var/lib/odoo
addons_path = /usr/lib/python3/dist-packages/odoo/addons,/mnt/extra-addons*
list_db = False
dbfilter = ^<ODOO_DB_NAME>\Z
proxy_mode = True
admin_passwd = <ODOO_MASTER_PASSWORD or random>
```

An older image writes fewer of these lines: `proxy_mode` came with release 5.0.4, and `list_db` and `dbfilter` came earlier, with the database manager's lock. Look at the file before you count on a line.

`/mnt/extra-addons` is the custom-modules volume. It is written as the pattern `/mnt/extra-addons*` so Odoo skips it quietly while no module is in it (a plain path would log "invalid addons directory" on every start and every `odoo` command) and loads it at the next start once a module is there. Odoo checks the pattern only when it starts, so after adding the first module, restart Odoo in its container (see [stack-and-runtime.md](stack-and-runtime.md#restarting-odoo)).

`data_dir` is always `/var/lib/odoo` (`ODOO_DATA_DIR` in the script). The file is regenerated on each pod start — manual edits are lost on restart.
