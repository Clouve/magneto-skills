# Stack & Runtime

Odoo 19.0 FINAL (`release.py`: `version_info = (19, 0, 0, FINAL, 0, '')`). Requires Python 3.10–3.14 (`MIN_PY_VERSION = (3, 10)`, `MAX_PY_VERSION = (3, 14)`), PostgreSQL ≥ 13 (`MIN_PG_VERSION = 13`).

## Entry points

`odoo-bin` and `setup/odoo` are identical shims — both execute `odoo.cli.main()`:

```
#!/usr/bin/env python3
import odoo.cli
if __name__ == "__main__":
    odoo.cli.main()
```

`odoo` (the installed script from `setup.py`'s `scripts=['setup/odoo']`) is the same. All three are equivalent. Use whichever is on `$PATH` — in this container it is `odoo`.

## Subcommands (`odoo/cli/command.py`)

If no subcommand is given, `server` is the default. Known built-in subcommands (one `.py` per file in `odoo/cli/`):

| Subcommand | Purpose |
|---|---|
| `server` | Start the HTTP/WSGI server (default when no subcommand) |
| `shell` | Interactive Python REPL with ORM env |
| `db` | Database management utilities |
| `module` | Module operations |
| `neutralize` | Neutralize a production database for staging |
| `scaffold` | Generate module skeleton |
| `populate` | Populate database with test data |
| `deploy` | Deploy a module to a running instance |
| `cloc` | Count lines of Odoo-specific code |
| `upgrade_code` | Assist with version upgrades |

Addons can register additional commands via `cli/<command>.py` in their module directory.

## Process model (`odoo/service/server.py`)

Selection logic in `start()`:

- `workers = 0` (default) → **ThreadedServer**: single process, multi-threaded. Odoo runs this way here, as the child of tini, the container's PID 1 (see [Restarting Odoo](#restarting-odoo)).
- `workers > 0` → **PreforkServer**: parent + worker child processes.
- Gevent: selected only if `odoo.evented` is true (not used in this deployment).

**Signal handling (ThreadedServer):**

| Signal | Effect |
|---|---|
| `SIGTERM` (first) | Graceful shutdown — waits up to 1 s for in-flight requests |
| `SIGTERM` (second) | Forced exit (`os._exit(0)`) |
| `SIGINT` (first) | Same as first `SIGTERM` |
| `SIGHUP` | Sets `server_phoenix = True`, initiates re-exec of the process |
| `SIGQUIT` | Dumps stack traces (no shutdown) |

## Restarting Odoo

tini is PID 1 in the Odoo container. It runs the entrypoint, which starts the clouve-ops `sshd` in the background, detached, and then `exec`s into `/usr/bin/python3 /usr/bin/odoo -c /etc/odoo/odoo.conf`. So Odoo and `sshd` are both tini's children, and `sshd` keeps running while Odoo restarts. On images built from 2026-11-03 on, Odoo runs as the `odoo` user (the entrypoint drops to it before the `exec`), never as root. tini reaps finished processes and passes signals on to Odoo. To restart Odoo, run the skill's script. It sends `SIGHUP` to PID 1 over the clouve-ops channel and waits until Odoo answers:

```bash
bash /clouve/skills/odoo/plugin/skills/odoo/scripts/restart.sh
```

Never send the signal by hand. While Odoo is stopped or its first install runs, the start script is there instead of Odoo, and the signal ends it; the script checks for that and restarts nothing ([When a stand-in answers](#when-a-stand-in-answers)).

Odoo gives in-flight requests up to a second, logs "Initiating server reload", and re-executes itself with the same arguments (`_reexec()` in `odoo/service/server.py`). The container keeps running, `sshd` and your SSH session survive, and `/web/health` answers again within seconds. Checked on Odoo 19 on 2026-10-20: about half a second on a small database, two restarts in a row, same container, no container restart. Checked again on the 2026-11-02 image, with tini: Odoo re-executed itself as the same process, tini stayed PID 1, and clouve-ops could still log in. The new process reads `odoo.conf` and `addons_path` again, so it loads a module folder just added to `/mnt/extra-addons`. It does not rerun the entrypoint, so environment changes don't apply.

Odoo images built before 2026-11-02 have no tini. There the entrypoint `exec`s straight into Odoo, which is PID 1, and the same script restarts it: it finds Odoo as PID 1 or as its child. Odoo never reaps processes it didn't start, so on those images every finished SSH session leaves a `<defunct>` process behind until the container restarts. Each one holds nothing but a process-table slot.

Odoo images built before 2026-11-03 put the database password on Odoo's command line (their entrypoint passed `--db_password`). From 2026-11-03 on, Odoo reads it from `odoo.conf` only, which the image writes from the deployment's settings at every start. Never `ALTER ROLE` the database user yourself. For a new database password: if your organization's admins see Database password on the deployment's Settings tab, one of them can press Rotate database password there. Otherwise Clouve support can do it for you. It sets a new password in the database and in the deployment's settings, and restarts Odoo and the AI Assistant (this session ends), so Odoo is down for a minute or two. A deployment can still run an older image, so never print a command line in the Odoo container: no `cat` of a `/proc/*/cmdline` file and no `ps` that shows arguments (`ps aux`, `ps -ef`). The restart script prints none.

Installing or upgrading a module needs no restart (see [playbooks/install-or-upgrade-module.md](../playbooks/install-or-upgrade-module.md)). Don't send `SIGTERM` or `SIGKILL` to Odoo or to tini: Odoo exits, and the container stops with it. And don't hand restarts to the tenant: the Clouve dashboard has no restart button.

## When a stand-in answers

While Odoo's start is stopped for Clouve support, or while its first install runs, a stand-in answers on port 8069 instead of Odoo. It answers `/` and `/web/health` with `200` and a page titled "Odoo needs Clouve support" or "Odoo is being set up", and every answer has the header `X-Clouve-Standin: odoo`. At those times a `200` tells you nothing about Odoo. `scripts/verify-health.sh` says which page answers.

- **Stopped.** Read the note with `sudo cat /var/lib/odoo/.clouve-state/needs-attention` over the clouve-ops channel and tell the user its reason. Stop there: no restart, no `odoo` command, no module work, restore or repair of your own. An `odoo` command that installs or upgrades makes the database when it is missing, with an admin whose password is `admin`. Never remove the note or `/var/lib/odoo/.clouve-state/installed`. Clouve support repairs or restores the site.
- **Being set up.** The first install is still running, and a restart would end it. Tell the user, and check again in a few minutes.

## Canonical paths (this image)

| Path | Role |
|---|---|
| `/etc/odoo/odoo.conf` | Configuration file, written by the entrypoint at every container start. The `odoo` user's, mode 600. It holds `db_password` and `admin_passwd` in plain text: never print it whole. On this release's image it also has `list_db = False` and a `dbfilter` for `${ODOO_DB_NAME}` |
| `/var/lib/odoo` | Data directory (`data_dir`): filestore, sessions, addons cache |
| `/mnt/extra-addons` | Custom/community addons mount point |
| `/usr/lib/python3/dist-packages/odoo/addons` | Core Odoo addons (shipped in image) |

These are hardcoded in `entrypoint.sh` (`ODOO_CONF`, `ODOO_DATA_DIR`) and in the generated `odoo.conf` `addons_path` line.
