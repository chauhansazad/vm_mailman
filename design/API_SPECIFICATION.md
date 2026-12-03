# API specification (revised: extend the official plugin)

Two parts: (A) the Perl functions in the new `mailman3-lib.pl` that the CGIs
and `virtual_feature.pl` call, and (B) the subset of the Mailman Core REST API
they use. No new network API is exposed.

## A. Internal Perl API (`mailman3-lib.pl`)

No new network API and no subprocess protocol: CGIs call Perl functions
directly (SYSTEM_ARCHITECTURE E1). Conventions:

* Every function returns `($result, $error)`; `$error` is a plain message
  (HTML-escaped by the caller) or undef.
* Functions taking a list or domain re-check `can_edit_list` / `can_edit_domain`
  as defence in depth; CGIs check first.
* Paged functions take `($page, $count)` with `$count` capped at 200 and return
  `{ entries => [...], total_size => N }`.

### A.1 REST transport

| Function | Purpose |
|---|---|
| `mm3_rest_creds()` | Parse `[webservice]` `hostname`, `port`, `use_https`, `api_version`, `admin_user`, `admin_pass` from `mailman.cfg`; refuse if hostname is not loopback |
| `mm3_rest($method, $path, \%body?, \%query?)` | `make_http_connection` with `Authorization: Basic`, JSON body via `convert_to_json`, response via `convert_from_json`; timeout 10s; maps 4xx/5xx to errors |
| `mm3_versions()` | `GET /system/versions`, cached per request |

### A.2 Domain-scoped functions (owners, resellers, master)

| Function | Mailman REST used | Phase |
|---|---|---|
| `mm3_list_lists($dom?, $page, $count)` | `GET /3.1/lists` or `GET /3.1/domains/{d}/lists` | 2 |
| `mm3_create_list($fqdn, \%settings)` | `POST /3.1/lists`, then `PATCH /3.1/lists/{id}/config` | 2 |
| `mm3_delete_list($list_id)` | `DELETE /3.1/lists/{id}` | 2 |
| `mm3_get_config($list_id)` / `mm3_set_config($list_id, \%changes)` | `GET`/`PATCH /3.1/lists/{id}/config`; keys validated against the GET result | 3 |
| `mm3_roster($list_id, $role, $page, $count)` | `GET /3.1/lists/{id}/roster/{role}` | 3 |
| `mm3_find_members(\%criteria, $page, $count)` | `POST /3.1/members/find` | 4 |
| `mm3_add_member($list_id, $email, $name, $role, \%flags)` | `POST /3.1/members` (`pre_verified`, `pre_confirmed`, `pre_approved`, `send_welcome_message`) | 4 |
| `mm3_remove_member($member_id)` / `mm3_remove_members($list_id, \@emails)` | `DELETE /3.1/members/{mid}` / `DELETE /3.1/lists/{id}/roster/member` with `emails` | 4 |
| `mm3_import_members($list_id, \@rows, $dry_run)` | repeated `POST /3.1/members`, per-row result | 4 |
| `mm3_member_prefs($member_id, \%prefs)` | `PATCH /3.1/members/{mid}/preferences` | 4 |
| `mm3_held($list_id)` / `mm3_held_action($list_id, $rid, $action, $reason)` | `GET /3.1/lists/{id}/held`, `POST /3.1/lists/{id}/held/{rid}`; action ∈ accept, reject, discard, defer | 4 |
| `mm3_sub_requests($list_id)` / `mm3_sub_request_action($list_id, $token, $action)` | `GET /3.1/lists/{id}/requests`, `POST /3.1/lists/{id}/requests/{token}` | 4 |
| `mm3_bans(...)`, `mm3_header_matches(...)` | `/3.1/lists/{id}/bans`, `/3.1/lists/{id}/header-matches` | 4 |
| `mm3_archivers($list_id, \%set?)` | `GET`/`PATCH /3.1/lists/{id}/archivers` | 5 |
| `mm3_export_domain($dom)` / `mm3_import_domain($dom, $json, $dry_run)` | combination of the above; used by `feature_backup`/`feature_restore` | 6 |

### A.3 Master-admin-only functions

| Function | Effect |
|---|---|
| `mm3_preflight()` | read-only detection (INSTALLATION_DESIGN §2) |
| `mm3_install_plan(\%inputs)` / `mm3_install_run($plan, $dry_run)` | step engine |
| `mm3_postfix_inspect()` / `mm3_postfix_apply()` / `mm3_postfix_rollback($backup)` | merge with backup, `postfix check`, reload |
| `mm3_service_status()` / `mm3_service_action($unit, $action)` | `$unit` ∈ mailman3, mailman3-web, postgresql, postfix; `$action` ∈ start, stop, restart, reload |
| `mm3_queues()` | `GET /3.1/queues` |
| `mm3_domain_create($dom, $alias_domain?)` / `mm3_domain_delete($dom)` | `POST`/`DELETE /3.1/domains` (used by `feature_setup`/purge page) |
| `mm3_django_superuser(...)` | replaces current `super.cgi` logic, master only (P6) |

## B. Mailman Core REST API (verified against Mailman 3.3.10 docs, M5)

* Base: `http://localhost:8001/3.1/` (from `[webservice]`), HTTP basic auth.
* Collections support `count` and `page`; responses carry `entries`,
  `total_size`, `start`, `http_etag`.
* `list_id` form (`ant.example.com`) and `fqdn_listname` form
  (`ant@example.com`) are both accepted in `/lists/{...}`; we always use
  `list_id` in URLs and treat `mail_host` as the authoritative domain.
* Writes use `application/json`.

Resources used (from `src/mailman/rest/docs/*.rst`): `domains`,
`domains/{d}/lists`, `domains/{d}/owners`, `lists`, `lists/find`,
`lists/{id}/config`, `lists/{id}/roster/{role}`, `lists/{id}/held`,
`lists/{id}/held/count`, `lists/{id}/requests`, `lists/{id}/bans`,
`lists/{id}/archivers`, `lists/{id}/header-matches`, `members`,
`members/find`, `members/{mid}/preferences`, `bans`, `queues`,
`system/versions`, `system/configuration`, `users`, `addresses`.

List config keys we plan to expose (present in 3.3.10 `listconf.rst`; to be
re-checked on 3.3.8 in Phase 4): `advertised`, `archive_policy`,
`default_member_action`, `default_nonmember_action`, `emergency`,
`max_message_size`, `member_roster_visibility`, `process_bounces`,
`subscription_policy`, `unsubscription_policy`, `display_name`,
`description`, `subject_prefix`, `send_welcome_message`, `reply_goes_to_list`.

HyperKitty search and archive export are **not** part of the Core REST API.
We will link to HyperKitty's own search page and use HyperKitty's documented
export (`/hyperkitty/list/<list>/export/<name>.mbox.gz`, to verify in Phase 6)
or Django management commands; until verified, these features stay "not
implemented".
