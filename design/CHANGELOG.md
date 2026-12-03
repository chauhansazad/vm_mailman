# Changelog

## Unreleased

### Phase 2 — lists through REST, safer Postfix changes
- Mailman 3 lists are listed, created and deleted through the REST API. Lists whose names contain dots, and the same list name in two domains, now work.
- CGIs identify Mailman 3 lists by full address (`find_list`, `list_key`); Mailman 2 keeps plain names.
- Creating a list creates its Mailman domain if needed; a failure part-way removes the half-created list.
- Postfix: Mailman maps are appended without expanding existing `$variables`, main.cf is backed up (0700 dir), `postfix check` gates the change, and the backup is restored on failure. Reload only after a good check.
- New master-only "Add Mailman maps to Postfix" action on the status page.
- List names, domains and descriptions are HTML-escaped on the list and search pages.
- Fix: deleting a Mailman 2 list on Postfix 3 now removes its aliases (the check used the Postfix version instead of the Mailman version).
- Tests: `t/mm3-lists.t` (39) and `t/mm3-postfix.t` (31) with a stateful fake REST server and a stubbed Postfix module.

### Phase 1 — foundation
- `mailman3-lib.pl`: Mailman 3 REST client (loopback only, direct connection, JSON errors) with paging helper.
- `mm3_status.cgi`: read-only Mailman 3 status page for the master admin.
- `t/mm3-rest.t`: 39 unit tests against a fake REST server.
- `tests/vm/README.md`: disposable VM test steps.

### Phase 0 revision — extend the official plugin (2026-12-03)
- Redesigned as an extension of `virtualmin/virtualmin-mailman` (Perl, REST API, upstream PRs).
- Added EXISTING_PLUGIN_ANALYSIS.md with problems found in the official plugin.

### Phase 0 — Discovery and design (2026-12-03)
- Added design documents, compatibility matrix, threat model and test strategy.
- No code, packages or server configuration changes.
