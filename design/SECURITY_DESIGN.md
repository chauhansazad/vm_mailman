# Security design and threat model (revised: extend the official plugin)

## 1. Assets

| Asset | Where | Sensitivity |
|---|---|---|
| Subscriber addresses and preferences | PostgreSQL `mailman3` | personal data |
| Archived messages | PostgreSQL `mailman3web` + HyperKitty attachments | personal / possibly private |
| Mailman REST admin credentials | `mailman.cfg`, `mailman-web.py` (no extra copy) | full control of all lists |
| HyperKitty archiver API key, Django `SECRET_KEY` | config files | archive injection / session forgery |
| DB passwords | config files | data access |
| Postfix configuration | `/etc/postfix` | delivery for **all** domains on the server |
| Root on the server | — | everything |

## 2. Trust boundaries

1. Internet → Webmin (port 10000, authenticated).
2. Internet → Apache/Nginx → Mailman Web (public web UI, Django auth).
3. Internet → Postfix → LMTP → Mailman Core (untrusted email content).
4. Webmin root process (plugin CGIs) → Mailman REST on localhost.
5. Master-admin-only CGIs → system changes (packages, Postfix, Apache, systemd).
6. Domain owner A ↔ domain owner B (same Webmin, different domains).

## 3. Controls

| Area | Control |
|---|---|
| Authentication | Webmin login only; no separate login for the plugin. Mailman Web keeps its own Django auth for list members/owners |
| Authorisation | Per CGI: `get_module_acl`, `can_edit_domain`, feature enabled on domain, list's `mail_host` must belong to an allowed domain; global pages require `master_admin()`. Central function `mm3_require_domain($d)` / `mm3_require_list($list)` so checks can't be forgotten; a test enumerates every CGI and asserts it calls one of them |
| CSRF | Webmin referer check (V5) **plus** our own token: per-session random token stored server-side in the module state dir, embedded in every POST form, compared in constant time; all mutations POST-only |
| Input validation | Allow-list regexes: list local part `^[a-z0-9][-_.a-z0-9]{0,63}$`, domain = existing Virtualmin domain name only, email = RFC 5321 subset + length limits, numeric settings range-checked, enum settings checked against values returned by Mailman |
| Output escaping | `&html_escape` on every value from Mailman (subjects, names, addresses are attacker-controlled via email) |
| Command injection | New code passes no user value to a shell: REST replaces CLI calls for Mailman 3; remaining commands (`postconf`, `postfix check`, `mailman aliases`, `systemctl`) use fixed arguments or `quotemeta`-quoted validated values, matching upstream's existing practice; system-changing functions are only reachable from master-admin CGIs |
| Path traversal | Uploads go to a fresh `mkdtemp` 0700 dir, filenames ignored; backup restore extracts with member-path validation (no absolute, no `..`, no links) |
| Uploads | CSV/TXT imports ≤ 5 MB, parsed as text, row limit, dry-run default |
| REST API exposure | `[webservice] hostname: localhost`; verify step checks no non-loopback listener on 8001; Apache config never proxies it |
| Secrets | Generated from `/dev/urandom` (32 bytes); config files keep distro modes (`mailman.cfg` 0640 root:list); never in argv (psql via stdin; REST creds read from `mailman.cfg` in-process), never in logs (log writer redacts keys named `*pass*`, `*secret*`, `*key*`, `*token*`); `.gitignore` blocks secret files |
| Least privilege | DB roles without superuser; no new users or sudo rules; Core as `list`, web as `www-data` (distro defaults) |
| Audit | `webmin_log` for every mutation (who, what, domain, list) + `log_parser.pl`; installer JSON-lines log |
| Rate limiting | Webmin's own login lockout covers authentication; mutating plugin actions add a per-user token bucket (e.g. 60/min) to limit accidental bulk abuse. Mailman Web rate limits are Django-side and out of our scope |
| Archive defaults | New lists: `archive_policy: private`, `member_roster_visibility: moderators`, `subscription_policy: confirm` |
| Destructive actions | Typed confirmation (list name / domain), preview of what will be deleted, backup offered first |
| Postfix safety | Merge-only, `postfix check` gate, automatic rollback (INSTALLATION_DESIGN §5) |

## 4. Threat model (STRIDE)

| # | Threat | Boundary | Mitigation | Residual risk |
|---|---|---|---|---|
| T1 | Domain owner A edits/reads lists or members of domain B by changing a URL parameter | 6 | List domain derived from Mailman data, `can_edit_domain` on every request; cross-domain tests | Low |
| T2 | CSRF: admin visits a malicious page that posts to the plugin | 1 | Referer check + token + POST-only | Low |
| T3 | Stored XSS via email subject/sender shown in moderation queue | 3→1 | Escape all Mailman-sourced output; tests with payload corpus | Low |
| T4 | Command injection through list name, email or CSV content | 1 | No shell; validation; argv lists | Low |
| T5 | REST API reachable from internet → full takeover of lists | 2 | localhost bind, verify step, no proxy | Low |
| T6 | Secrets leaked in logs, `ps`, backups, Git | all | redaction, stdin passing, backups 0600 and documented as sensitive | Medium (backups contain secrets by necessity; documented) |
| T7 | Installer breaks mail for unrelated domains | 5 | merge-only Postfix, `postfix check`, rollback, Phase 3 acceptance test with existing domains | Medium until Phase 3 proven |
| T8 | Malicious backup archive restores files outside target | 1 | path validation, restore preview, master-admin only | Low |
| T9 | Domain owner reaches a master-only CGI directly  | 5 | `master_admin()` check inside every such CGI; test enumerates CGIs × roles | Low after fix |
| T10 | Bulk import used to subscribe victims (spam) | 1 | owner-only, default `pre_verified=false` → Mailman sends confirmation unless master admin opts out; rate limit | Low-Medium |
| T11 | Supply chain: unverified downloads | 5 | only signed distro apt repositories; no pip in v1 | Low |
| T12 | Repudiation of admin actions | 1 | `webmin_log` entries with user + IP | Low |
| T13 | DoS via huge CSV / huge member list page | 1 | size limits, pagination through REST `count/page` | Low |
| T14 | Django `SECRET_KEY` / archiver key reuse across reinstalls | 2 | keep existing on repair, rotate on explicit action | Low |

## 5. Logging rules

Log: who, action, object identifiers, result, duration. Never log: passwords,
REST credentials, API keys, full message bodies, full subscriber lists. Email
addresses are logged only for single-member actions (needed for audit).

## 6. Security tests (see TEST_STRATEGY)

Authorisation matrix tests, CSRF negative tests, XSS payload rendering tests,
injection fuzzing of every validator, archive path traversal tests,
listener check for port 8001, secret-file mode checks, log-redaction tests.
