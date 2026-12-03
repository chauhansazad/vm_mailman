# Sources and verification log

All research done on 2026-12-03. "Verified" means read directly from the
source below, not recalled from memory. Anything not listed here is an
assumption and is marked as such in the design documents.

## Virtualmin / Webmin

| # | Source | What was verified |
|---|---|---|
| V1 | Virtualmin plugin guide — https://www.virtualmin.com/documentation/developer/plugins/ | Plugin = Webmin module with `virtual_feature.pl`; function names and signatures (`feature_name`, `feature_label`, `feature_check`, `feature_setup`, `feature_modify`, `feature_delete`, `feature_disable`/`feature_enable`, `feature_suitable`, `feature_depends`, `feature_clash`, `feature_validate`, `feature_backup`/`feature_restore`, `feature_links`, `feature_always_links`, `feature_webmin`, `settings_links`, `theme_sections`, `template_input`/`template_parse`, `virtusers_ignore`); packaging as `.wbm.gz`, `makemoduledeb.pl`; Webmin root `/usr/share/webmin` on Debian-family |
| V2 | `virtualmin/virtualmin-gpl` git HEAD (commit dated 2026-12-02, module version 8.3.0) | Exhaustive list of hook names Virtualmin core actually calls through `plugin_call`/`plugin_defined` (grep of source). Confirms `feature_always_setup`, `feature_always_delete`, `feature_backup_opts`, `feature_backup_name`, `feature_startstop`, `feature_start_service`/`feature_stop_service`, `feature_sysinfo`, `feature_warnings`, `feature_global_links` exist in addition to V1. `can_edit_domain` handles reseller/owner rights |
| V3 | `virtualmin/virtualmin-mailman` git HEAD (2026-06-10, module version 6.13) | **Official plugin already has partial Mailman 3 support** when the distro `mailman3` package is used: drives `mailman` CLI (`create`, `remove`, `members`, `addmembers`, `delmembers`, `aliases`), appends `hash:<var>/data/postfix_lmtp` to `transport_maps`/`local_recipient_maps` and `hash:<var>/data/postfix_domains` to `relay_domains`, and adds Apache `ProxyPass /mailman3 unix:/run/mailman3-web/uwsgi.sock|uwsgi://localhost/` per domain. Uses `feature_webmin` with an ACL `dom` list, `feature_links` cat `services`, `defaultacl dom=*` |
| V4 | `virtualmin/virtualmin-nginx` git HEAD | Example of a modern plugin layout and `t/*.t` tests (including `-vm.t` tests intended for a test VM) |
| V5 | Webmin module guide — https://webmin.com/docs/development/creating-modules | `module.info`, `config-<os>`, `config.info`, `defaultacl`, `acl_security.pl`, `install_check.pl`, `postinstall.pl` (`module_install`), `uninstall.pl` (`module_uninstall`), `log_parser.pl`; `%access = &get_module_acl()`; every CGI must re-check ACL; `init_config` blocks untrusted referers; `webmin_log(action, type, object, \%params)` |
| V6 | Virtualmin OS support — https://www.virtualmin.com/docs/os-support/ | Grade A: Debian 12, 13; **Ubuntu 24.04 and 26.04** (Ubuntu 22.04 is no longer listed) |

## Mailman 3

| # | Source | What was verified |
|---|---|---|
| M1 | Virtualenv install — https://docs.mailman3.org/en/latest/install/virtualenv.html | Upstream method: Python 3.9–3.13, `/opt/mailman`, pip `mailman`, `mailman-web`, `mailman-hyperkitty`, PostgreSQL DBs `mailman` + `mailmanweb`, `/etc/mailman3/{mailman.cfg,settings.py,mailman-hyperkitty.cfg}`, units `mailman3.service`, `mailmanweb.service`, `qcluster.service`, cron `mailman-web runjobs`, `mailman digests --periodic`, `mailman notify`; never expose REST API beyond host |
| M2 | MTA docs — https://docs.mailman3.org/projects/mailman/en/latest/src/mailman/docs/mta.html (3.3.11b1 docs) | `[mta]` keys, LMTP 127.0.0.1:8024, Postfix `transport_maps`/`local_recipient_maps` = `hash:<var>/data/postfix_lmtp`, `relay_domains = hash:<var>/data/postfix_domains`, `recipient_delimiter = +`, `unknown_local_recipient_reject_code = 550`, `owner_request_special = no`; `alias_domain` + `postfix_vmap` for virtual alias domains |
| M3 | Core config — https://docs.mailman3.org/en/latest/config-core.html | `[webservice]` example; "administrative API and must not be exposed to the public internet"; add Mailman values to existing Postfix settings rather than replacing them |
| M4 | REST docs — https://docs.mailman3.org/projects/mailman/en/latest/src/mailman/rest/docs/rest.html | Basic auth via `[webservice] admin_user/admin_pass`, default port 8001, versioned URL `/3.1/` |
| M5 | Mailman 3.3.10 sdist from PyPI, `src/mailman/rest/docs/*.rst`, `src/mailman/config/schema.cfg`, `src/mailman/config/postfix.cfg` | Endpoint paths listed in API_SPECIFICATION.md; `[webservice]` keys `hostname, port, use_https, show_tracebacks, api_version, admin_user, admin_pass, workers, configuration`; `[postfix] postmap_command, transport_file_type` |
| M6 | PyPI JSON API | Latest upstream: mailman 3.3.10 (2024-10-02), mailman-web 0.0.9, postorius 1.3.13, hyperkitty 1.3.12, django-mailman3 1.3.15, mailmanclient 3.3.5, mailman-hyperkitty 1.2.1 |

## Distribution packages

| # | Source | What was verified |
|---|---|---|
| D1 | tracker.debian.org (mailman3, mailman-suite, postorius, hyperkitty) | Versions per Debian suite (see COMPATIBILITY_MATRIX.md); mailman3 in testing is **marked for autoremoval** (alembic/gunicorn bugs), "RFH" from maintainers |
| D2 | archive.ubuntu.com `Packages.xz` for jammy, noble, resolute (+updates/security) | Versions per Ubuntu suite; **jammy (22.04) ships no `mailman3` core package** |
| D3 | Ubuntu `.deb` contents for `mailman3` and `mailman3-web` (noble, resolute) | Debian-family layout: Core runs as `list:list`, `/etc/mailman3/mailman.cfg` (managed by `ucf`, mode 0640 root:list), `layout: debian`, var `/var/lib/mailman3`, logs `/var/log/mailman3`, `/usr/bin/mailman`, unit `mailman3.service` (`Wants=mariadb.service`, not PostgreSQL); web unit `mailman3-web.service` runs uWSGI with `/etc/mailman3/uwsgi.ini`, socket `/run/mailman3-web/uwsgi.sock`, uid `www-data`, qcluster attached; Django settings `/etc/mailman3/mailman-web.py`; ships `/etc/mailman3/apache.conf` and `nginx.conf` serving under `/mailman3`; DB via `dbconfig-common` (debconf); default REST creds `restadmin/restpass` replaced by postinst-generated `admin_pass` |

## Not yet verified (must be checked on a test VM in Phase 1–3)

- Exact behaviour of `dbconfig-pgsql` non-interactive preseeding for `mailman3` and `mailman3-web`.
- Whether Debian 12 / 13 package file layout matches the Ubuntu packages inspected (same Debian source, expected but not observed).
- How Virtualmin's Postfix setup (virtual alias domains via `virtual_alias_maps`) interacts with Mailman's `relay_domains` map; whether `alias_domain` is required.
- virtualmin-nginx plugin API for adding a proxy location to a domain.
- Webmin CSRF behaviour beyond referer checking on the installed Webmin version.

## Added for the revised design (extend the official plugin)

| # | Source | What was verified |
|---|---|---|
| V7 | `virtualmin/virtualmin-mailman` full git history and GitHub search API | 67 commits since 2017, maintainers Jamie Cameron and Ilia Ross; 4 issues, 0 pull requests ever; CI via `webmin/webmin-ci-cd` with automated PR review; GPL-3.0 |
| V8 | `virtualmin-mailman` source (`super.cgi`, `index.cgi`, `virtualmin-mailman-lib.pl`, `virtual_feature.pl`) | Findings P1–P8 in EXISTING_PLUGIN_ANALYSIS.md |
| V9 | `webmin/webmin` master `web-lib-funcs.pl` | `make_http_connection($host,$port,$ssl,$method,$page,$headers,...)` accepts any HTTP method; `http_download`/`http_post` support basic auth; `convert_to_json`/`convert_from_json`; `execute_command`; referer check honours `$trust_unknown_referers` / `referers_none` |
| V10 | `virtualmin-gpl` `dkim-lib.pl` | Virtualmin installs OS packages with `software::update_system_install($pkg)` |
