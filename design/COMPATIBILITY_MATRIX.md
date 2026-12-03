# Compatibility matrix

Status values: **supported** (passes the full test plan on a disposable VM),
**unsupported** (installer refuses), **not yet tested** (installer refuses
unless the admin passes an explicit override, and says so in the report).

As of Phase 0 nothing has been tested, so nothing is **supported** yet. The
"Target" column says what we plan to make supported.

## Operating systems

| OS | Virtualmin grade (V6) | Mailman Core pkg | mailman3-web | Postorius | HyperKitty | Django | Python | PostgreSQL | Postfix | Status | Target |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Debian 12 bookworm | A | 3.3.8-2~deb12u2 | 0+20200530-2.1 | 1.3.8-3+deb12u1 | 1.3.7-1 | (not checked) | 3.11 (assumed, verify) | 15 (assumed, verify) | (verify) | not yet tested | supported (distro packages) |
| Debian 13 trixie | A | 3.3.10-2 | 0+20240312-1+deb13u1 | 1.3.13-1+deb13u1 | 1.3.12-3 | (not checked) | (verify) | (verify) | (verify) | not yet tested | supported (distro packages) — **first target** |
| Ubuntu 22.04 jammy | **not listed** | **none** | 0+20200530-2 | 1.3.5-1 | 1.3.5-1+really1.3.4-1 | 3.2.12 | 3.10.6 | 14 | 3.6.4 | unsupported | unsupported in v1 (no Core package; would need upstream venv; Virtualmin dropped it from Grade A) |
| Ubuntu 24.04 noble | A | 3.3.8-3.1ubuntu0.1 | 0+20200530-2.1 | 1.3.10-1 | 1.3.7-1ubuntu2 | 4.2.11 | 3.12.3 | 16 | 3.8.6 | not yet tested | supported (distro packages) |
| Ubuntu 26.04 resolute | A | 3.3.10-0ubuntu3 | 0+20240312-2 | 1.3.13-1ubuntu1.1 | 1.3.12-3ubuntu1 | 5.2.9 | 3.14.3 | 18 | 3.10.6 | not yet tested | candidate (not in the original spec; Python 3.14 is above upstream's stated 3.13 ceiling, relies on Ubuntu patches) |
| RHEL/Alma/Rocky 8–10 | A | no distro package (EPEL not checked) | — | — | — | — | — | — | — | unsupported | out of scope v1 |

Upstream latest (PyPI, M6): mailman 3.3.10, postorius 1.3.13, hyperkitty
1.3.12, mailman-web 0.0.9, django-mailman3 1.3.15, mailmanclient 3.3.5,
mailman-hyperkitty 1.2.1.

Note: Debian 12 and Ubuntu 24.04 carry older Postorius/HyperKitty (1.3.7–1.3.10)
than Debian 13 / Ubuntu 26.04 (1.3.12–1.3.13). The plugin must query
`GET /3.1/system/versions` and feature-gate list settings by the Core version
actually installed.

## Control panel

| Panel | Status | Notes |
|---|---|---|
| Virtualmin GPL 8.x on Webmin 2.x | not yet tested | primary target; reference source V2 is 8.3.0 |
| Virtualmin Pro 8.x | not yet tested | same plugin API; Pro-only hooks (`mailbox_defaults_*`) not used |
| Webmin without Virtualmin | unsupported | plugin depends on `virtual-server`; a Webmin-only mode is not planned |
| Virtualmin 7.x | not yet tested | decide after Phase 1 whether to support |

## Web server

| Server | Status | Notes |
|---|---|---|
| Apache 2.4 + mod_proxy_uwsgi (Virtualmin default) | not yet tested | primary; same mechanism the official plugin uses (V3) |
| Nginx via virtualmin-nginx | not yet tested | Phase 3; needs plugin API verification |

## Database

| DB | Status | Notes |
|---|---|---|
| Local PostgreSQL (distro version) | not yet tested | required by spec |
| MariaDB/MySQL | unsupported | packages support it, spec does not |
| SQLite (package default) | unsupported | installer migrates away from it / refuses to manage |

## Conflicts detected by preflight

| Existing state | Action |
|---|---|
| Mailman 2 (`/usr/lib/mailman`, `mailman` pkg) | existing plugin behaviour unchanged; Mailman 3 installer refuses; migration documented |
| Lists created by the current official plugin (CLI-based) | adopted as-is: Mailman is the source of truth, REST sees them; `list-domains` file kept only for Mailman 2 |
| Upstream venv install in `/opt/mailman` | detect and report; management works if REST credentials are configured in module config; installer does not touch it |
| Mailman 3 distro package already configured (SQLite or MariaDB) | report; adopt only after explicit confirmation |
