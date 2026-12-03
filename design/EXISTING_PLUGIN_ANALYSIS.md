# Analysis of the official virtualmin-mailman plugin

Source: `github.com/virtualmin/virtualmin-mailman`, master at commit `b34dd30`
(2026-06-10), module version 6.13, GPL-3.0. Read on 2026-12-03. Findings are
from reading the code; items marked **verify** must be confirmed on a test VM.

## 1. Project health

* Maintainers: Jamie Cameron (code) and Ilia Ross (CI, releases). 67 commits
  since 2017; last functional change 2025-06-19 (encoding fix).
* GitHub: 4 issues ever, all closed; **0 pull requests ever**. Contribution
  process for outside PRs is untested. CI builds the module via
  `webmin/webmin-ci-cd` and runs an automated AI code review on PRs.
* Tests: `t/all_ok.t` only (`Test::Strict` syntax check of every Perl file).

## 2. What Mailman 3 support already exists

Detection is by version: `get_mailman_version()` runs `mailman version` and
every Mailman 3 path is a `>= 3` branch. On Debian 11+ the
`config-debian-linux-11-ALL` file points at the distro `mailman3` layout
(`/usr/lib/mailman3/bin/mailman`, `/etc/mailman3/mailman.cfg`,
`/run/mailman3-web/uwsgi.sock`).

| Area | Current Mailman 3 behaviour |
|---|---|
| List create/delete | `mailman create --owner ... -d list@dom`, `mailman remove`; shell string with `quotemeta` |
| List inventory | Reads directory names in `/var/lib/mailman3/lists` and splits on the **first dot**, plus a local `list-domains` file keyed by bare list name |
| Members | `mailman members`, `addmembers`, `delmembers` through temp files |
| Settings, moderation, archives | Not in the plugin; "Manage" button sends the user to Postorius |
| Web UI | Per domain: Apache `Alias` for static files and `ProxyPass /mailman3 unix:/run/mailman3-web/uwsgi.sock|uwsgi://localhost/` added to the domain's vhosts. Apache only |
| Postfix | On list creation, appends `hash:<var>/data/postfix_lmtp` to `transport_maps` and `local_recipient_maps`, and `hash:<var>/data/postfix_domains` to `relay_domains`, then runs `mailman aliases`. No backup, no `postfix check`, no rollback |
| Django superuser | `index.cgi` form for master admin; `super.cgi` creates user / sets password via `mailman-web shell` / `createsuperuser` and a pty helper |
| Backup/restore | Tars the per-list directories under `lists_dir` and the `archives` dirs |
| Install | None: `feature_check` fails until Mailman is present |

## 3. Problems found (to fix as part of this work)

| # | Problem | Severity | Evidence |
|---|---|---|---|
| P1 | Security issue, reported privately to the maintainers. Details withheld until it is fixed or disclosed. | High | — |
| P2 | Mailman 3 keeps list settings, members and moderation in its **database**, not in list directories, and HyperKitty archives are in the Django DB. The tar-based `feature_backup` therefore does not capture Mailman 3 lists. | High (verify) | `virtual_feature.pl` `feature_backup` |
| P3 | `feature_restore` deletes existing lists of the domain before restoring, without preview. | Medium | `feature_restore` |
| P4 | Inventory splits `list.domain` on the first dot, so list names containing dots break, and the `list-domains` file is keyed by bare name, so `news@a.com` and `news@b.com` collide unless `append_prefix` is set. | Medium | `list_lists` |
| P5 | Postfix edits have no backup, validation or rollback, and adding a Virtualmin virtual-alias domain to `relay_domains` may conflict with Virtualmin's own maps. | Medium (verify) | `create_list` |
| P6 | Superuser password entered in a plain `ui_textbox`, then written to a temp file and sent through a pty with a fixed `sleep(10)`. | Low | `index.cgi:168`, `set_django_superuser_pass` |
| P7 | Django `ALLOWED_HOSTS` is never updated for the domains the proxy is added to (**verify** whether the Debian `mailman-web.py` default accepts them). | Unknown | grep finds no handling |
| P8 | Only Apache is handled for the web UI. | Gap | `setup_mailman_web_proxy` |
