# System architecture (revised: extend the official plugin)

Decision (2026-12-03, project owner): instead of a new module, extend
Virtualmin's official `virtualmin-mailman` plugin so it fully manages Mailman 3.
See EXISTING_PLUGIN_ANALYSIS.md for what exists today.

## 1. Summary

All work happens in a fork of `virtualmin/virtualmin-mailman`, on topic
branches, delivered upstream as a series of small pull requests. The module
name, config files, ACL model and Mailman 2 behaviour stay as they are. Every
new behaviour lives behind the existing `get_mailman_version() >= 3` branch.

```
 Browser ──HTTPS──> Webmin miniserv (auth, session, referer check)
                         │
                         ▼
   virtualmin-mailman CGIs (Perl, ui-lib)        virtual_feature.pl (Virtualmin hooks)
   • existing: index, add, delete, members...    • existing hooks, MM3 branches improved
   • new MM3 pages: settings, members,
     moderation, archives, status, install
                         │
          mailman3-lib.pl (new, Perl)
          • REST client: make_http_connection + convert_to/from_json
          • creds read from /etc/mailman3/mailman.cfg [webservice] (root-readable)
          • Postfix merge with backup + `postfix check` + rollback
          • package install through Webmin `software` module
                         │ HTTP basic auth, localhost:8001 only
                         ▼
  Mailman Core (distro pkg, user list) ◄─LMTP 127.0.0.1:8024─ Postfix
          │ archiver
          ▼
  mailman3-web (uWSGI socket) = Postorius + HyperKitty ◄── Apache /mailman3 proxy per domain
          │
  PostgreSQL (target) — distro packages default to SQLite via dbconfig-common
```

## 2. Key decisions (proposed)

| # | Decision | Why |
|---|---|---|
| E1 | **Perl only, Webmin libraries only.** No Python backend, no helper daemons, no sudo rules. | Upstream is pure Perl and has no other runtimes; a Python service would very likely block the PRs. Webmin CGIs already run as root after Webmin's own auth, so the "privileged helper" role is filled by master-admin-only CGIs calling fixed library functions. This replaces spec §4.2/§4.3's Python backend (spec allowed Python "where appropriate"). |
| E2 | **Switch Mailman 3 operations from the CLI to the REST API.** | Fixes P4 (inventory), gives settings, moderation, pagination and structured errors. Webmin's `make_http_connection` supports any method (PATCH/DELETE) and `convert_from_json` exists. |
| E3 | Read REST credentials directly from `/etc/mailman3/mailman.cfg` (0640 root:list). No copy of the secret. | Fewer secret files; Webmin runs as root. |
| E4 | Keep the plugin's per-domain `/mailman3` web model; add Nginx support and `ALLOWED_HOSTS` handling. A dedicated web hostname becomes an optional later feature. | Matches how the plugin already works, smallest upstream change. |
| E5 | Distro packages (Debian 12/13, Ubuntu 24.04; 26.04 candidate), installed through Webmin's `software::update_system_install` (same as Virtualmin's DKIM install). | Signed apt repos; the method Virtualmin already uses. |
| E6 | Postfix changes keep using the `postfix` Webmin module (as today) but gain backup, `postfix check`, rollback, and a decision on `relay_domains` vs `alias_domain` proven on a VM. | Fixes P5. |
| E7 | Authorisation stays Virtualmin's: master admin, reseller, domain owner. Every new CGI calls one shared check; master-only pages call `master_admin()` in the CGI itself. | Applies to existing CGIs too. |
| E8 | Backups for Mailman 3 export lists through REST (domain, list config, rosters by role, member preferences) to JSON, plus HyperKitty mbox export once verified; restore recreates via REST, preview first. | Fixes P2/P3. |

## 3. File plan (new or changed in the fork)

| File | Change |
|---|---|
| `mailman3-lib.pl` (new) | REST client, list/member/moderation functions, Postfix merge, status checks |
| `virtualmin-mailman-lib.pl` | MM3 branches call `mailman3-lib.pl`; MM2 code untouched |
| `virtual_feature.pl` | MM3 branches of setup/delete/backup/restore/check use REST |
| `super.cgi`, `index.cgi` | password field, access-check audit |
| `mm3_*.cgi` (new) | list settings, members (search/paginate/import/export), moderation, archives, status/diagnostics, install wizard |
| `lang/en`, `help/` | strings and help |
| `config-debian-linux-*`, Ubuntu configs | verify paths per OS |
| `t/` | new unit tests with a fake REST server; VM tests |

## 4. Out of scope for v1

Mailman 2 changes (beyond not breaking it), remote Mailman Core, MariaDB, Exim,
external DNS changes, RHEL family, Ubuntu 22.04.
