# Install & Bootstrap

## The two install paths

1. **Upstream web installer** — `installer/install.php`. Multi-step wizard: DB creds → create tables → create first admin → post-install settings. This is what you get on a Gibbon install done by hand on a bare LAMP server.
2. **Clouve auto-install** — `apps/gibbon/image/installer/auto.php` (in Clouve's magneto repo). A CLI script that drives the same `Gibbon\Install\Installer` class non-interactively, reading env vars. This is the only path used by the app.

Both end in the same state: `config.php` written, schema loaded, first admin user created, post-install settings persisted to `gibbonSetting`.

## The container's first-boot flow

Source of truth: `apps/gibbon/image/installer/entrypoint.sh` (in Clouve's magneto repo).

```
docker run
  └─ entrypoint.sh (under tini, PID 1)
     ├─ Keep Apache from serving /installer
     ├─ Set Apache LogLevel from $GIBBON_LOG_LEVEL
     ├─ Block on mysqladmin ping -h $DB_HOST
     ├─ The install gate decides, from root's record in /var/www/html/.clouve-state/,
     │  config.php and the people in the database:
     │    ├─ installed site        → go on
     │    ├─ new volume, empty DB  → install
     │    ├─ first install cut off → remove what it left, then install again
     │    └─ anything else         → stop for Clouve support (note + stand-in page, no Apache)
     ├─ On an install, behind the "Gibbon is being set up" stand-in:
     │    ├─ install.sh
     │    │    ├─ upgrade.sh  (cp -prf the pristine package to /var/www/html)
     │    │    └─ php auto.php  (run the headless installer, as www-data)
     │    ├─ write clouve/installed/$GIBBON_VERSION
     │    └─ write .clouve-state/installed
     ├─ If ENABLE_MOODLE_INTEGRATION=true and its marker is missing: run GIBBON_INTEGRATION_SQL_*
     ├─ If clouve/installed/$GIBBON_VERSION does NOT exist (we're upgrading from an older version):
     │    ├─ upgrade.sh  (cp -prf the new package over the old files)
     │    └─ write clouve/installed/$GIBBON_VERSION
     ├─ refresh-vendor.sh  (the image's PHP libraries)
     ├─ empty /var/www/html/uploads/cache/
     ├─ update-config.sh
     │    ├─ put $DB_{HOST,NAME,USER,PASSWORD} in config.php
     │    └─ UPDATE gibbonSetting SET value=$GIBBON_URL WHERE name='absoluteURL'
     ├─ Write /etc/cron.d/gibbon-cron
     ├─ service cron start
     └─ exec apache2-foreground
```

This is the 5.0.3 image. Up to 5.0.2 there was no gate: a start installed whenever `clouve/installed/` was missing, and it made that folder before the install. So a first install that was cut off passed for an installed site.

**Idempotency:** every phase is guarded. A start on an installed volume never installs, skips the upgrade when the version marker matches, always clears the upload cache, always reapplies env-var-driven config, and always restarts cron. A site whose `config.php` or people are gone is not installed again either: the start stops for Clouve support ([operations-and-signals.md](operations-and-signals.md#when-a-stand-in-answers)).

## What `auto.php` actually does

From `apps/gibbon/image/installer/auto.php` (in Clouve's magneto repo), which is placed into `/var/www/html/installer/auto.php` and invoked with CWD set to that directory:

1. Loads `version.php`, fakes `$_SERVER['PHP_SELF']` and `$_SERVER['HTTP_HOST']` so the web-oriented installer code works in CLI.
2. Bootstraps `gibbon.php` (DI container).
3. Builds two data arrays from env vars:
   - `$data` — DB connection (`databaseServer`, `databaseName`, `databaseUsername`, `databasePassword`, `demoData`).
   - `$user_data` — first admin (title/firstName/surname/email/username/passwordNew) plus post-install settings (`absoluteURL`, `systemName`, `organisationName`, `organisationNameShort`, `installType="Production"`, `timezone`, `country`, `currency`, `statsCollection="N"`, `cuttingEdgeCode="No"`).
4. Calls the same `InstallController` / `Installer` the web UI uses:
   - `parseConfigSubmission` → `useConfigConnection` → `createConfigFile` → `install` (loads schema) → `createUser` → `setPersonAsStaff(1, 'Teaching')` → iterate post-install `setSetting` for each scope.
5. Emits plain text progress. Exits 0 on success. On settings failure prints `settings failed. Will trigger RecoverableException` but does not throw.

Because it reuses Gibbon's own installer classes, an `auto.php` install is **byte-identical** to a web install — same rows, same guid format, same `config.php` template.

## `config.php` — what's in it

Generated from `installer/config.twig.html` via the `Installer::createConfigFile` method. Contents (after install):

```php
<?php
$databaseServer = 'gibbon-mysql';
$databaseUsername = 'gibbon';
$databasePassword = '<secret>';
$databaseName = 'gibbon';
$guid = '<36-char guid>';  // Installer::randomGuid()
$caching = 10;             // default
$version = '30.0.01';
// plus optional extras: $cuttingEdgeCode, $statsCollection, $sessionHandler, etc.
```

**The `$guid` is the tenant's install identity.** Cookie names, session names, and various internal scopes are derived from it. Changing the `$guid` after install logs everyone out and orphans session state. Do not edit it.

**`$version` in `config.php` is NOT the authoritative "current schema version."** The authoritative one is `SELECT value FROM gibbonSetting WHERE scope='System' AND name='version'`. The `Updater` class compares the file's `$version` to the DB's `gibbonSetting.version` to decide whether `update.php` needs to run.

## Install sentinels (there are several — know which one to look at)

| Sentinel | Meaning |
|---|---|
| Presence of `/var/www/html/config.php` (non-empty) | Gibbon considers itself "installed." `Core::isInstalled()` checks this. Our cron wrapper (`gibbon-cron.sh`) uses it too. |
| `/var/www/html/.clouve-state/installed` (root's, from 5.0.3) | The install gate's record that the first install finished. With it, no start installs on this volume again. `installing` without it means a first install was cut off, and the next start does it again. `needs-attention` is the note of a stopped start. Never change or remove any of them. |
| `/var/www/html/clouve/installed/30.0.01` file | Clouve image's per-version marker. If present, a start skips the upgrade. It no longer decides whether Gibbon is installed. |
| `/var/www/html/clouve/installed/.moodle-integration-setup` | Set once after `ENABLE_MOODLE_INTEGRATION=true` runs — prevents re-running integration SQL. While it is missing, every start tries again. |
| `gibbonSetting(scope='System', name='version').value == $version in version.php` | DB is on the same version as the code. If they drift, `update.php` believes an upgrade is required. |

If any of these disagree with each other, something went wrong in the boot flow. The fix depends on which disagree — see [troubleshooting.md](troubleshooting.md).

## Locale / timezone

Default locale is `en_US` (hard-coded in `auto.php`). Available locales live in the `gibboni18n` table; each has `installed` and `active` flags. Adding a new language = downloading a `.po` bundle (Gibbon has an in-UI "Manage Languages → Install" flow that fetches from the `i18n` service) and toggling the flag.

Timezone, country, and currency are post-install settings stored in `gibbonSetting` (scope `System`). Changing them after install does not touch any data — safe. The attendance, the timetable and the scheduled mail follow the time zone. From release 5.0.4 the launch form asks for it (`GIBBON_TIMEZONE`, filled in with the browser's own), and only a new site takes it from there. Before that every new site got `America/Los_Angeles`. If the school is somewhere else, an administrator changes it in Gibbon under Admin, System Admin, System Settings. Nobody gets a second mail that day ([../playbooks/scheduled-tasks.md](../playbooks/scheduled-tasks.md#the-time-zone)).
