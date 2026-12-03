# Virtualmin integration (revised: extend the official plugin)

The official plugin already implements most hooks below (V3). "Change" says what this work alters; Mailman 2 behaviour is never changed.

Every hook named here was verified to exist in Virtualmin core source (V2) or
the official plugin guide (V1). Hooks we do **not** use are listed so nobody
assumes they are automatic.

## 1. Module layout

The existing layout of `virtualmin-mailman` is kept (module.info, config-<os>,
config.info, defaultacl, virtual_feature.pl, virtualmin-mailman-lib.pl, *.cgi,
lang/, help/, t/). New files: `mailman3-lib.pl`, `mm3_*.cgi`, `log_parser.pl`
entries for new actions, extra `t/` tests. Packaging stays with the upstream CI
(`webmin/webmin-ci-cd`), which builds `.wbm.gz`/packages.

## 2. Hooks implemented

| Hook | Purpose here | Phase |
|---|---|---|
| `feature_name` | existing, unchanged | — |
| `feature_label($edit)` | label on create/edit server pages | 1 |
| `feature_check()` | MM3: also check REST connectivity and Postfix integration; message links to the new install wizard | 1 |
| `feature_suitable($parent, $alias, $super)` | Not for alias domains in v1 (returns 0 when `$alias`) | 1 |
| `feature_depends($d)` | Requires the `mail` feature; returns error otherwise | 1 |
| `feature_clash($d)` | unchanged | — |
| `feature_validate($d)` | Checks Mailman domain exists and Postfix maps contain it | 4 |
| `feature_setup($d)` | `POST /3.1/domains` (idempotent); uses `$virtual_server::first_print/second_print` for output | 4 |
| `feature_modify($d, $oldd)` | Domain rename: Mailman has no domain-rename API → **refuse with documented manual procedure** (see §5) | 4 |
| `feature_delete($d)` | Retain lists by default (detach + report); never deletes data in the hook | 4 |
| `feature_disable($d)` / `feature_enable($d)` / `feature_disname($d)` | Disable = set every list of the domain to hold all posts (`emergency` moderation) and record previous state; enable restores it. Verify list config key `emergency` on target versions first | 4 |
| `feature_losing($d)` | Explains that lists are retained, not deleted | 4 |
| `feature_links($d)` | existing link, unchanged | 1 |
| `feature_webmin($d, \@others)` | existing, unchanged | 1 |
| `settings_links` | new: "Mailman 3" status/install/diagnostics for master admin | 1 |
| `theme_sections` | Dashboard panel (`for_master=1`, `for_reseller=0`, `for_owner=0` in v1) | 1 |
| `feature_backup` / `feature_restore` / `feature_backup_name` / `feature_backup_opts` / `feature_backup_parse` | MM3 branch rewritten: REST export to JSON (fixes P2), restore with preview, no blind delete (P3) | 7 |
| `template_input` / `template_parse` | existing template hooks; add MM3 default list settings | 4 |
| `virtusers_ignore($d)` | Only if we ever create Virtualmin aliases (not planned) | — |

## 3. Hooks deliberately not used

`feature_import`, `feature_bandwidth`, `feature_limits_*` (list-count limits
are a possible later addition), mailbox_* hooks, database_* hooks
(Mailman's DBs are system-wide, not per-domain), `feature_always_*`.

## 4. Permissions

* Every CGI starts with `&ReadParse(); our %access = &get_module_acl();`.
* Domain-scoped pages require `dom` param, load `virtual_server::get_domain_by("dom", ...)`,
  then require **both** `virtual_server::can_edit_domain($d)` (V2: handles master,
  reseller, owner) and the existing `can_edit_list` / ACL `dom` match and `$d->{'virtualmin-mailman'}`.
* List-scoped pages derive the domain from the list's `mail_host` returned by
  Mailman (never from a separate form field) and apply the domain check.
* Global pages (installer, services, Postfix, backups, security) require
  `virtual_server::master_admin()`.
* Every state-changing CGI requires POST; Webmin's referer check applies, plus a token if upstream agrees (SECURITY_DESIGN §3).
* Existing CGIs are audited for the same checks.

## 5. Lifecycle gaps that become documented manual actions

| Event | Why not automatic | Manual action provided |
|---|---|---|
| Domain rename | Mailman Core has no domain rename; lists are keyed by `list@domain` | UI wizard: create new domain, export/import lists, keep old one until verified |
| Domain delete | Hook can't ask for confirmation | Plugin "Detached domains" page to purge with explicit confirmation + retention choice |
| Restore onto a server where the list already exists | Risk of overwrite | Restore preview, skip by default |

## 6. To verify on the Phase 1 VM before coding against them

- That `feature_webmin`-granted access with a `dom` ACL appears for an owner login.
- Output of `virtual_server::master_admin()` and `can_edit_domain` for reseller accounts.
- `theme_sections` rendering in current Authentic theme.
- Whether Webmin on the target version provides a CSRF token helper; else use our own (SECURITY_DESIGN §3).
