# Operations & Signals

## What "healthy" looks like

A healthy Gibbon container in this app satisfies all of the below. Run these checks whenever the user asks "is this working?"

1. **HTTP**. Run `scripts/verify-health.sh` first: it tells Gibbon from the stand-in. By hand, `curl -sI http://gibbon/index.php` from inside the Magneto Agent container returns `200 OK` with no `X-Clouve-Standin` header, and the login page renders (html contains `Gibbon`). With `X-Clouve-Standin: gibbon` in the headers, Gibbon isn't serving, whatever the status: see [When a stand-in answers](#when-a-stand-in-answers).
2. **DB reachability**. `MYSQL_PWD="${GIBBON_DB_PASSWORD:-$(clv-secret GIBBON_DB_PASSWORD)}" mysqladmin -h gibbon-mysql -u gibbon ping` returns `mysqld is alive`.
3. **`gibbonSetting(version) == /var/www/html/version.php $version`**. If they drift, an upgrade is pending.
4. **Cron running**. Inside the `gibbon` container, over the `clouve-ops` channel: `sudo service cron status` → `cron is running`, and the runner's `status` shows each task's last run (from release 5.0.4). The commands are under [Diagnosing "are my scheduled tasks running?"](#diagnosing-are-my-scheduled-tasks-running) below. `scripts/verify-health.sh` lists the tasks that wait for the school's yes. They are notes, not failures.
5. **Uploads writable**. `uploads/cache/` owned by `www-data`, mode 755. Gibbon writes compiled templates here on every request.
6. **No PHP fatal errors**. They go to Apache's error log, which is the container's own output and usually not readable from here ([shell-access.md](shell-access.md#the-apache-error-log)). Checks 1 to 3 and the user's report are your signals; Clouve support can read the container log.

The Clouve healthcheck configured in `apps/gibbon/clv-docker-compose.yml` (in Clouve's magneto repo) is an HTTP GET against `/index.php`, port 80, initial delay 60s, interval 30s, timeout 15s, failure threshold 15. Clouve's orchestrator restarts the container when it fails this for 7.5 minutes after having passed it once. A container that hasn't passed it yet and refuses it is restarted after about 10 minutes, or after about 8.5 in a version published before 5.0.6.

## When a stand-in answers

While Gibbon's start is stopped for Clouve support, or while its first install runs, a stand-in answers on port 80 instead of Gibbon. It answers `/` and `/index.php` with `200` and a page titled "Gibbon needs Clouve support" or "Gibbon is being set up", and every answer has the header `X-Clouve-Standin: gibbon`. At those times a `200`, and the word Gibbon on the page, tell you nothing about Gibbon. `scripts/verify-health.sh` says which page answers.

- **Stopped.** Read the note with `sudo cat /var/www/html/.clouve-state/needs-attention` over the clouve-ops channel and tell the user its reason. Stop there: run no upgrade step, restore, migration or repair of your own. Never remove the note or `/var/www/html/.clouve-state/installed`. Clouve support repairs or restores the site.
- **Being set up.** The first install is still running. Tell the user, and check again in a few minutes.

## Where logs live

### In the `gibbon` container (over the `clouve-ops` SSH channel, [shell-access.md](shell-access.md))

The two Apache files are links to `/dev/stdout` and `/dev/stderr` (the `php:8.3-apache` base image's setup), and both end up in the container's log, so there is nothing to read in them, even over SSH. The rest are files you can read with `sudo`.

| Path | What's in it | Rotation |
|---|---|---|
| `/var/log/apache2/access.log` | Apache access log | Docker-managed (the container's log) |
| `/var/log/apache2/error.log` | Apache errors + PHP errors | Same |
| `/var/log/gibbon-cron.log` | The scheduled tasks' output, with a line for each start, end and failure | Not rotated. It starts empty in a new container |
| `/var/www/html/var/log/` | Gibbon's own Monolog output (depending on settings) | Gibbon-managed |
| The container's log (`docker logs <container>`) | Apache access + error, and the start's lines | Docker-managed |

### Accessible to the tenant

- **Gibbon UI: System Admin → View Logs** — reads `gibbonLog`, the in-DB event log (logins, setting changes, module installs, rollover runs). Not the Apache log.
- Not Apache's or PHP's errors: those are the container's own output, and the tenant's Clouve dashboard doesn't show it. Clouve support can read it, so a question about it goes in a support ticket.

### Accessible from Magneto Agent

From inside this container, you can:
- `curl` Gibbon's HTTP endpoint for page responses.
- Query the DB (read-only with gibbon user, write with the same).
- Read `gibbonLog` via SQL.
- Read the files inside the `gibbon` container over the `clouve-ops` channel: `/var/log/gibbon-cron.log`, `/var/www/html/config.php` (it holds the database password: check it, never print it).

If the tenant needs something from Apache's log, it's the container's own output, which neither of you can read. Clouve support can: put the time and the page in a support ticket. (`./logs.sh gibbon` is a magneto developer script for a local docker compose; a tenant doesn't have it.)

## The in-container cron daemon

Source: `apps/gibbon/image/installer/gibbon-cron.sh`. Details in `apps/gibbon/README.md`, "Scheduled Tasks". Both are in Clouve's magneto repo.

Gibbon has no scheduler of its own, only a folder of PHP scripts (`/var/www/html/cli/`). The container runs Debian `cron`, and `/etc/cron.d/gibbon-cron` starts `gibbon-cron.sh` every minute (on an image from before 5.0.4, on the schedule in `$GIBBON_CRON_INTERVAL`). From release 5.0.4 it starts fifteen of those scripts by these rules:

- Each has a fixed hour in the time zone set in Gibbon. The weekly ones run on the school's last school day of the week.
- By itself a task starts only when the school can turn it off in Gibbon, when it writes only to staff who asked for it, or when it is one of the parents' two summaries. The other six wait for the school's yes. On a copy of a site, all fifteen wait.
- A task that writes to people never writes twice on one day. If the container starts after its hour, it counts as run that day.
- A task that fails is recorded as failed, with a line in the log.

**[../playbooks/scheduled-tasks.md](../playbooks/scheduled-tasks.md) has the table of tasks, the commands, and what to say and ask before a task is turned on.** Never run a script in `cli/` yourself: it writes to people at once.

`system_backgroundProcessor.php` is in the same folder and isn't scheduled. Gibbon starts it itself, with arguments (a report that is made in the background, for example).

**On an image from before 5.0.4** each script ran every 24 hours, or every 7 days, counted from the container's first start, so its hour was a matter of chance. Only the parents' two summaries did their work. The others were started from the wrong folder and failed, and their time in `/var/log/gibbon-cron.state/` was written all the same. An Upgrade to the current image fixes that. Such an image's `gibbon-cron.sh` takes no commands and starts tasks, whatever you write after it, so don't run it.

### Diagnosing "are my scheduled tasks running?"

```bash
SSHPASS="${CLOUVE_OPS_PASSWORD:-$(clv-secret CLOUVE_OPS_PASSWORD)}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null clouve-ops@${GIBBON_HOST} '
  sudo service cron status                     # Is cron alive?
  sudo tail -n 60 /var/log/gibbon-cron.log     # One line for each start, end and failure
  if [ -f /clouve/gibbon/installer/gibbon-tasks.php ]; then
    sudo /clouve/gibbon/installer/gibbon-cron.sh status   # Each task: its hour, whether it is on, its last run
  fi
'
```

The log is quiet between tasks: a minute in which nothing is due writes no line.

## Clearing the upload cache

`/var/www/html/uploads/cache/` holds compiled twig templates and cached rendered pages. It's wiped on every `entrypoint.sh` run, so the next container start clears it. If you see stale rendering (e.g. a CSS change didn't take effect after an upgrade), clear it now: the user has no restart button for the app.

The first choice is Gibbon's own **System Admin → Cache Manager → Clear Cache**, which the admin runs from the Gibbon UI. You can also empty it yourself over the `clouve-ops` channel, after telling the user: `sudo find /var/www/html/uploads/cache -mindepth 1 -delete`. Keep the folder itself: `entrypoint.sh` expects it at the next start.

## Metrics / observability the tenant sees

- The Clouve dashboard shows no container metrics (uptime, memory, CPU) and no container log for the app. Clouve support can look at those for a support ticket.
- Gibbon admin UI: **System Admin → System Overview** shows version, last login, basic counts.
- Gibbon admin UI: **System Admin → View Logs** (the `gibbonLog` event log).

Claude Code should not intermediate any of this: surface it as "Gibbon's System Overview has this" or "run this query to see."

## Limits of what this skill can observe

Every skill user should know, and you should say so when relevant:
- Apache's access and error logs, PHP errors included, are the `gibbon` container's own output. Nothing in this pod can read them, SSH included ([shell-access.md](shell-access.md#the-apache-error-log)). The same goes for the container's start-up messages from `entrypoint.sh`.
- Everything else inside the `gibbon` and `gibbon-mysql` containers is reachable over the `clouve-ops` channel: files under `/var/www/html`, `/var/log/gibbon-cron.log`, `service cron status`, `config.php` (check it, never print it).
- We CAN also: query Gibbon's DB over the pod network, HTTP-fetch Gibbon's public pages, and read anything in the Magneto Agent container's own filesystem.

When the answer to a diagnostic question is in the container's own output, say so plainly and leave it to Clouve support, rather than inventing output.
