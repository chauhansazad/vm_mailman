# Changelog

## Unreleased

### Phase 1 — foundation (in progress)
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
