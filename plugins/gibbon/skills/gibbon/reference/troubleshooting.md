# Troubleshooting — failure modes seen in the wild

Ordered by how often they actually occur. For each: symptoms, the first thing to check, and the fix.

## 1. Stale upload cache after an upgrade

**Symptoms.** After bumping the app's Gibbon version, a page renders with the old CSS/JS, or a TinyMCE editor stops saving, or a form shows fields from the previous version.

**First check.** Has the `gibbon` container started since the version bump? `entrypoint.sh` wipes `uploads/cache/` at every start, so a cache older than the bump is stale.

**Fix.** From the Gibbon UI, go to **System Admin → Cache Manager → Clear Cache**, or empty `uploads/cache/` over the `clouve-ops` channel ([operations-and-signals.md](operations-and-signals.md#clearing-the-upload-cache)). The next container start clears it too, but the user has no restart button for the app.

## 2. `max_input_vars` exhausted during rollover or mass import

**Symptoms.** Rollover runs but some students' enrolments are missing. An import "succeeded" but skipped rows. Form saves only update half the fields.

**First check.** `SELECT COUNT(*) FROM gibbonPerson WHERE status='Full'` and compare to `max_input_vars` (shipped at 8000). Any form submission that has N×(fields per row) POST vars exceeding that silently truncates.

**Fix.** Temporarily bump `max_input_vars` via `.htaccess` at `/var/www/html/.htaccess`:
```
php_value max_input_vars 20000
```
The image already writes `php_value max_input_vars 8000` there — the user can raise it. No container restart required. Rerun the failed operation. **If rollover was partial, restore from backup first.**

## 3. Charset / collation mismatch — MariaDB instead of MySQL

**Symptoms.** Install fails with `Specified key was too long; max key length is 767 bytes` or similar. Foreign keys can't be added. `utf8mb4` tables refuse to be created with `utf8mb3` collation.

**First check.** `SELECT VERSION()` — is it MySQL 8.0.x or MariaDB? This app ships MySQL 8.0 via `gibbon-mysql`. If a tenant or ops swapped it for MariaDB, expect installation issues.

**Fix.** Use MySQL 8.0 (the app default). v30.0.01 specifically fixed `default collation in gibbon.sql causing installation issues for MariaDB systems`, but this app is tested on MySQL only. Do not advise a MariaDB swap.

## 4. `config.php` clobbered by the `update-config.sh` sed

**Symptoms.** After a container restart, `config.php` has `$databasePassword = '';` or a mangled value. Gibbon shows the DB-connection error page.

**First check.** Look at `$DB_PASSWORD`. Does it contain `/` or `&`? The image's `update-config.sh` escapes these before the sed, but earlier versions had a bug there. Double-check with the current script at `apps/gibbon/image/installer/update-config.sh` (in Clouve's magneto repo).

**Fix.** Restore `config.php` from the backup to get Gibbon back ([playbooks/rollback-from-backup.md](../playbooks/rollback-from-backup.md)). The password comes from the deployment's settings. If it has a `'` or a `\` in it, it needs a new one of letters and digits: if your organization's admins see Database password on the deployment's Settings tab, one of them can press Rotate database password there (Rotate database passwords, in a kit) (it makes one of letters and digits). Otherwise Clouve support can do it for you.

## 5. `gibbonSetting(version)` disagrees with `version.php`

**Symptoms.** Users get redirected to `/update.php` on every login. Admin UI shows `Update Required`. Cron scripts log SQL errors about missing columns.

**First check.** 
```sql
SELECT value FROM gibbonSetting WHERE scope='System' AND name='version';
```
Compare to the `$version` in `/var/www/html/version.php`. If file > DB, a migration is pending.

**Fix.** Visit `/update.php` as an admin. It runs `CHANGEDB.php` migrations between the DB version and the file version. If it fails partway, restore from backup and retry.

## 6. Cron is running, but no emails go out

**Symptoms.** Teachers say they're not getting "you forgot to take attendance" emails. Parents say they're not getting weekly summaries. Nobody hears about overdue library items.

**First check.** The possible causes, in order:
1. **Mailer not configured.** `SELECT value FROM gibbonSetting WHERE scope='System' AND name='enableMailerSMTP'` — if `N`, Gibbon uses PHP's built-in `mail()`, which in a container usually does nothing. The fix is to configure SMTP in System Admin → Email.
2. **The task waits for the school's yes, or is off.** From release 5.0.4 the library, petty cash and tutor mails go only after a yes, and on a copy of a site every task waits. The runner's `status` says so ([../playbooks/scheduled-tasks.md](../playbooks/scheduled-tasks.md)). Don't turn one on to test this.
3. **Its hour hasn't come, or the container started after it.** Each task has an hour in Gibbon's own time zone, and `status` shows both. A task whose hour had passed when the container started counts as run that day, and goes the next day.
4. **The task failed.** `status` shows `failed` with the day, and `/var/log/gibbon-cron.log` has the error.
5. **The image is from before 5.0.4.** Only the parents' two summaries worked there. An Upgrade fixes the rest.
6. **Cron isn't running.** `sudo service cron status` in the `gibbon` container, over the `clouve-ops` channel.

**Fix.** Depends on the cause. If `status` shows that the task ran, look at the mail server. Never run a script in `/var/www/html/cli` by hand to make up for a missed mail: people may get it twice.

## 7. Gibbon's `config.php` is gone, or pages go to the installer

**Symptoms.** Pages redirect to `/installer/install.php`, or a page titled "Gibbon needs Clouve support" answers.

**First check.** Run `scripts/verify-health.sh`. If a stand-in answers, follow [When a stand-in answers](operations-and-signals.md#when-a-stand-in-answers). Otherwise look at the file over the clouve-ops channel: `sudo ls -la /var/www/html/config.php`. Gibbon sends every page to its installer when the file is missing or empty.

**What the image does.** From 5.0.3 Apache answers `/installer` with `403`, so nobody can run the web installer. A start that finds `config.php` gone on a site that was installed stops for Clouve support and never installs again. A first install that was cut off is done again from the beginning by the next start.

**Fix.** With the user's ack, put back the newest `config.php` you have a backup of. With no backup, tell the user that Clouve support can write it again from the deployment's settings, and that the school's data in the database stays. Never run the installer, not by hand and not on an older image where the page still opens: over a database that has data, it duplicates rows and damages the site.

## 8. SSL / WebSocket issues (Magneto Agent side, but affects the app UX)

**Symptoms.** Magneto Agent's `/chat` terminal loads but stays blank. Browser console shows WebSocket connection refused. Repeated `/token` fetches with zero `/_clv/chat/ws` entries.

**First check.** See `CLAUDE.md` (in Clouve's magneto repo) — "Self-signed TLS certificates break WebSocket" section. This is an ingress / cert-issuer config, not Gibbon.

**Fix.** Reconfigure the ClusterIssuer with real ACME (HTTP-01 or DNS-01). Not in scope for the Gibbon DevOps skill — raise this as a platform issue.

## 9. Module install left orphan tables

**Symptoms.** Tenant installed an Additional module, later uninstalled it, but tables the module created are still in the DB. Or: install errored halfway and left the DB in a half-installed state.

**First check.** List tables matching the module's naming convention: `SHOW TABLES LIKE 'gibbon<ModuleSlug>%'` or whatever the module used. Cross-reference with whatever `install.sql` / `uninstall.sql` the module ships.

**Fix.** If the module's `uninstall.sql` doesn't drop its own tables (a common oversight), the tables live on. Decide with the user whether to `DROP TABLE` them manually — a safe operation only if the module is truly gone and the tables contain data that only that module reads. **Always `SELECT COUNT(*)` and report the row count before dropping.**

## 10. Login redirect loop after public registration

**Symptoms.** Users registering via the public-registration flow end up redirected back to login without a session.

**First check.** v30.0.00 fixed this specifically (see CHANGELOG: `fixed login redirect after public registration`). If running on a version older than 30.0.00, upgrade. If on 30.0.00+, check for a misconfigured `absoluteURL` — a mismatch between the URL in `gibbonSetting.absoluteURL` and the URL the browser is hitting breaks session cookie scoping.

**Fix.** Ensure `gibbonSetting.absoluteURL` matches `$GIBBON_URL` in the container env. Our `update-config.sh` auto-syncs this on every restart; verify with:
```sql
SELECT value FROM gibbonSetting WHERE scope='System' AND name='absoluteURL';
```

## 11. Moodle shows last year's courses, or a Gibbon user can't sign in to it (Moodle integration only)

**Symptoms.** Moodle's SSO login fails for Gibbon users. Course list in Moodle is last year's courses.

**First check.** `SELECT * FROM information_schema.VIEWS WHERE TABLE_SCHEMA='gibbon' AND TABLE_NAME IN ('moodleUser', 'moodleCourse', 'moodleEnrolment');`. A missing view means Gibbon's half of the integration didn't run: read the start's log.

**Fix.** Don't replace the views. `moodleCourse` follows a new school year by itself, and Moodle reads columns of it by name. Look at these instead, in this order:

1. **The year in Gibbon.** `SELECT name, status FROM gibbonSchoolYear ORDER BY sequenceNumber;`. The view has the courses of the year whose status is `Current`. If that is still last year, the admin changes it in Gibbon.
2. **Moodle's syncs.** In the moodle container, `php admin/cli/scheduled_task.php --list` as `www-data` shows when `\auth_db\task\sync_users` (accounts) and `\enrol_database\task\sync_enrolments` (courses and enrollments) run next. That is a time, or `ASAP` for one that is due. `Task disabled` means that nothing runs by itself, and `Plugin disabled` that somebody switched External Database off in Moodle, which stops its sync. A person without a Moodle account goes through [add-a-user.md](../playbooks/add-a-user.md).
3. **The course's short name.** `SHOW COLUMNS FROM moodleCourse LIKE 'moodleShortName';`. No row means a kit from before release 5.0.5. Moodle then makes no course for a class whose short name it already has from last year, and doesn't say so. Clouve support changes that on a running kit, so have the admin open a support ticket.

## 12. "Cannot write to config.php" during install

**Symptoms.** Auto-install fails with `config.php could not be created`. `auto.php` exits with RecoverableException.

**First check.** Is `/var/www/html/` writable by `www-data`? `ls -la /var/www/html/ | head`. The image's `upgrade.sh` always does `chown www-data:www-data`, so this is usually a volume-permissions issue (the `gibbondata` volume was mounted with a mismatched UID).

**Fix.** The next container start re-chowns the volume (`entrypoint.sh`) and runs the install again. The user has no restart button for the app, so they file a support ticket with the error. If the install fails again after that restart, the volume driver or storage class has a bad default ownership, and Clouve ops fixes it.
