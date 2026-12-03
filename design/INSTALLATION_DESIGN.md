# Installation design (revised: extend the official plugin)

The installer is a master-admin-only page in the plugin (`mm3_install.cgi`),
implemented in Perl in `mailman3-lib.pl`, plus a CLI wrapper script in the
module directory for automation (`install-mailman3.pl --plan plan.json
[--dry-run]`, root only). Both use the same step engine. Packages are
installed with Webmin's `software::update_system_install`.

## 1. Step engine

* A **plan** (JSON) is produced from wizard inputs + preflight results. It is
  shown to the admin and must be confirmed. The confirmed plan is stored at
  `$module_var_directory/install/<timestamp>/plan.json`.
* Each step has: `id`, `check()` (is it already done?), `apply()`, `verify()`,
  `rollback()` (or `rollback = none` with an explanation), `critical` flag.
* Runner: for each step → `check`; if done, record `skipped (already done)`;
  else back up touched files → `apply` → `verify`. On a critical failure:
  run `rollback` for this step and every completed step that declares one, in
  reverse order, then stop and report. Non-critical failures are reported as
  warnings, never hidden.
* Every step writes a JSON-lines record (`ts, step, action, result, detail`)
  to `install.log` in the run directory. Secrets are never written (see
  SECURITY_DESIGN §5).
* State file `state.json` records completed steps and component versions, so
  re-runs are idempotent and a later run offers **repair** or **upgrade**
  instead of reinstall.
* Dry-run executes only `check()` for every step and prints what would change.
* Long steps run in the background via Webmin's process tracking and the UI
  polls the log (Webmin CGIs must not block for apt runs).

## 2. Preflight (read-only, spec 6.1)

| Check | Method (all read-only) | Blocks install when |
|---|---|---|
| OS / release / arch | `/etc/os-release`, `dpkg --print-architecture` | not in COMPATIBILITY_MATRIX target rows, unless override |
| Virtualmin / Webmin versions | `virtual-server` `module.info`, `get_webmin_version()` | Virtualmin missing |
| Existing Mailman | `dpkg-query -W mailman mailman3 mailman3-web`, `/opt/mailman`, `/etc/mailman3/mailman.cfg`, running `mailman` processes, `virtualmin-mailman` module + domains using it | Mailman 2 present; unknown Mailman 3 install (unless adopt chosen) |
| Postfix | `postconf mail_version`, `systemctl is-active postfix`, `postconf -n` snapshot | Postfix missing or Virtualmin `mail_system` ≠ Postfix |
| Apache / Nginx | `apache2ctl -v`, `nginx -v`, `ss -ltnp` listeners, `a2query -m proxy_uwsgi` | neither present |
| PostgreSQL | `pg_lsclusters`, `psql --version`, existing roles/DBs named like `mailman*` | none (offer to install) — conflict if DB names exist and not ours |
| Python | `python3 --version` | below 3.9 |
| Disk / memory | `statvfs` of `/var/lib`, `/var/log`, `/var/backups`; `/proc/meminfo` | < 2 GB free disk or < 1 GB RAM (thresholds to tune in Phase 2) |
| Ports | 8001 (REST), 8024 (LMTP) free or held by Mailman | held by something else |
| Hostname / DNS | `getaddrinfo` of web hostname, compare with server IPs | warning only (cert issuance needs it later) |
| TLS | existing Virtualmin domain for web hostname and its cert | warning |
| Firewall | `firewalld`/`ufw` status if present | warning only; never changed |
| Postfix/web configs | list files that would be touched + checksums | — |

## 3. Wizard inputs (spec 6.2)

1. Web access: per-domain `/mailman3` path on each list domain (existing model). A dedicated web hostname is a later option.
2. Mailing-list domains — chosen from Virtualmin domains with mail enabled (multi-select); can be empty.
3. Site owner email.
4. Initial Django superuser: username + email. **No password field**: we use Django's password-reset email, or generate a one-time password shown once in the browser and never logged.
5. Web server: detected; Apache default.
6. Database: local PostgreSQL (only option in v1).
7. Archives: HyperKitty on/off; default archive visibility **private**.
8. HTTPS: use the Virtualmin domain's certificate (request Let's Encrypt through Virtualmin if absent).
9. Postfix integration: automatic merge (default) or "print the changes, I'll apply them".
10. Advanced: LMTP port, REST port, uWSGI processes.

## 4. Steps (spec 6.3), with distro-package method

| # | Step | Detail | Rollback |
|---|---|---|---|
| 1 | validate_os | matrix lookup | — |
| 2 | validate_dns | non-blocking warnings | — |
| 3 | check_resources_ports | as preflight | — |
| 4 | backup_files | tar of `/etc/postfix/{main.cf,master.cf}`, `/etc/mailman3/`, web vhost files for the web hostname, Virtualmin domain config for it; recorded with SHA-256 | restore source |
| 5 | install_packages | `DEBIAN_FRONTEND=noninteractive apt-get install` of fixed list `postgresql mailman3 mailman3-web python3-django-postorius python3-django-hyperkitty python3-mailman-hyperkitty libapache2-mod-proxy-uwsgi` (exact list re-verified per OS in Phase 2). **debconf preseed** `mailman3 mailman3/dbconfig-install boolean false` and same for `mailman3-web` so dbconfig-common does not create a SQLite DB — exact debconf keys to verify on VM. Only the distro's signed apt sources are used; no `curl | sh`. | `apt-get remove` of packages that were not installed before (never `purge`) |
| 6 | dirs | module state/backup dirs 0700. Core keeps distro user `list`, web keeps `www-data` | remove what we created if empty |
| 7 | postgres | roles `mailman3` and `mailman3web` (LOGIN, no superuser/createdb/createrole), DBs owned by each; random 32-byte passwords; passwords passed to `psql` via stdin, never argv | drop only DBs/roles created in this run and still empty |
| 8 | core_config | edit `/etc/mailman3/mailman.cfg` with an INI-aware merge (not template overwrite): `[database] class: mailman.database.postgresql.PostgreSQLDatabase`, `url`; `[mailman] site_owner`; `[mta]` LMTP 127.0.0.1:8024; keep ucf ownership semantics; mode 0640 root:list | restore backup |
| 9 | rest_api | `[webservice] hostname: localhost`, `port: 8001`, keep or generate random `admin_pass` (the Debian postinst already generates one, D3); no copy is made — the plugin reads `mailman.cfg` as root; verify listener bound to 127.0.0.1 only | restore backup |
| 10 | web_config | edit `/etc/mailman3/mailman-web.py`: DATABASES → PostgreSQL, `ALLOWED_HOSTS` = web hostname, `CSRF_TRUSTED_ORIGINS`, `MAILMAN_REST_API_*` from step 9, `MAILMAN_ARCHIVER_KEY` = new random key shared with `/etc/mailman3/mailman-hyperkitty.cfg`, `SECRET_KEY` kept if present | restore backup |
| 11 | migrations_static | `mailman-web migrate`, `collectstatic --noinput`, `compress`; run as `www-data` | none (forward-only; DB step rollback covers fresh installs) |
| 12 | workers | rely on distro: qcluster via uWSGI `attach-daemon`, `/etc/cron.d/mailman3*` present | — |
| 13 | postfix | see §5 | restore main.cf from backup, reload |
| 14 | webserver | ensure `proxy_uwsgi` enabled; per-domain `/mailman3` proxy is added by the existing `setup_mailman_web_proxy` when the feature is enabled on a domain (now with `configtest` before reload); add each such domain to `ALLOWED_HOSTS` (P7) | restore vhost backup, reload |
| 15 | https | uses each domain's existing Virtualmin certificate; never touches certs | — |
| 16 | systemd | drop-in `/etc/systemd/system/mailman3.service.d/virtualmin-mailman.conf` adding `After=/Wants=postgresql.service` (distro unit orders after MariaDB only, D3); `systemctl enable --now mailman3 mailman3-web` | remove drop-in |
| 17 | permissions | verify modes of every secret file | — |
| 18 | verify | §6 | — |
| 19 | report | stored and shown | — |

Steps 8–10 never write a file wholesale: they parse, change only owned keys,
and write atomically (temp file + rename) after backup.

## 5. Postfix merge (step 13; detail in Phase 3)

1. Snapshot `postconf -n` and backups (step 4).
2. Compute new values by **appending** (never replacing) to
   `transport_maps`, `local_recipient_maps` (`hash:/var/lib/mailman3/data/postfix_lmtp`)
   and `relay_domains` (`hash:/var/lib/mailman3/data/postfix_domains`); set
   `owner_request_special = no` only if unset or already `no`; check
   `recipient_delimiter` contains `+` — if set to something else, **stop and ask**
   (changing it affects existing mailboxes); set
   `unknown_local_recipient_reject_code` only if unset.
3. If any selected list domain is a Virtualmin virtual-alias domain, use the
   `alias_domain` mechanism and add `hash:/var/lib/mailman3/data/postfix_vmap`
   to `virtual_alias_maps` instead of `relay_domains` for that domain (M2).
   Proof required on a VM in Phase 3.
4. Apply with `postconf -e` (argv list, no shell), run `postfix check`; if it
   fails, restore and stop. Then `postfix reload`.
5. Ask Mailman to (re)generate maps: `mailman aliases` as user `list`.
6. Map type check: Mailman writes `hash` (default) or `regexp` maps (`[postfix] transport_file_type`, M5). Confirm the target Postfix still supports `hash:` (`postconf -m`); if not, configure `regexp`.
7. Verify: `postmap -q <list>@<domain> hash:.../postfix_lmtp` returns `lmtp:...`.

## 6. Verification (spec 6.5) — every item is measured, never assumed

| Item | How |
|---|---|
| Mailman Core | `systemctl is-active mailman3` + `GET /3.1/system/versions` |
| Mailman Web | `systemctl is-active mailman3-web` + socket exists |
| Postorius | HTTPS GET `https://<domain>/mailman3/postorius/lists/` → 200 |
| HyperKitty | HTTPS GET `https://<domain>/mailman3/hyperkitty/` → 200 |
| PostgreSQL | `pg_isready` + both roles can connect |
| Postfix | `systemctl is-active postfix` + `postfix check` |
| LMTP | TCP connect 127.0.0.1:8024 and `LHLO` banner |
| HTTPS | cert chain valid and SAN matches the domain |
| REST API | authenticated GET OK; unauthenticated GET → 401; not reachable on public IPs |
| Test list | create `mm3-selftest-<random>@<first domain>` (only if admin ticked "run delivery test"), then remove |
| Test delivery | send via local SMTP to the test list, poll archive / Core `GET /lists/{id}` `last_post_at` |

(URL paths for Postorius/HyperKitty under the Debian `urls.py` to confirm on VM.)

## 7. Uninstall (spec 17)

Three separate choices, each with its own confirmation: (a) disable the
feature / remove the plugin only — leaves Mailman running; (b) plus Mailman
packages (`apt-get remove`, data kept); (c) plus data — requires typing a confirmation phrase, takes a final backup first, then drops DBs and
`/var/lib/mailman3`. Postfix settings we appended are removed in (b)/(c) by
the same merge engine in reverse.
