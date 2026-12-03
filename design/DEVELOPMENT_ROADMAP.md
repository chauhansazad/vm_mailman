# Development roadmap (revised: extend the official plugin)

Work happens in a fork of `virtualmin/virtualmin-mailman`. Each phase ends
with a report (files, features, exact test commands and results, security
notes, remaining work, VM test steps) and waits for approval. Each phase is
cut into small PRs to upstream; nothing depends on upstream merging to keep
going, but the fork stays rebased on upstream `master`.

| Phase | Scope | Acceptance | Status |
|---|---|---|---|
| 0 | Discovery and design | Design based on verified sources | **revised — awaiting review** |
| 1 | **Fixes and foundation.** Fork + test VM scripts; fix a security issue reported privately to the maintainers (details withheld until disclosed) and P6; add `mailman3-lib.pl` REST client with unit tests against a fake REST server; read-only Mailman 3 status/diagnostics page (master admin) | Plugin still installs and behaves the same on a Debian 13 VM; P1 fixed and proven by a test; status page shows real REST/Postfix/service state; no config changes | not started |
| 2 | Lists through REST: inventory, create, delete (fixes P4); Postfix merge with backup/check/rollback (P5); decision on `relay_domains` vs `alias_domain` proven on VM | Existing domains and unrelated mail keep working (PFX-*); lists with dots and same names in two domains work | not started |
| 3 | List settings, owners/moderators | Settings validated against installed version; owner A cannot reach domain B | not started |
| 4 | Members (search, paging, import/export, bulk), moderation (held posts, subscription requests, bans) | MEM-*, MOD-* on real Mailman | not started |
| 5 | Archives: HyperKitty status, per-list archiver settings, links; Nginx proxy; `ALLOWED_HOSTS` (P7, P8) | ARC-*, WEB-* | not started |
| 6 | Backup/restore rewrite for Mailman 3 (P2, P3) | restore into a clean VM, preview before overwrite | not started |
| 7 | Install wizard (packages, PostgreSQL, Core/Web config, systemd drop-in, verification, rollback), update, uninstall | INST-* on each OS declared supported | not started |
| 8 | Hardening, docs, upstream release coordination | Release gate in TEST_STRATEGY §5 | not started |

The installer moved from Phase 2 to Phase 7: the plugin already works with a
manually installed distro Mailman, so management features can ship to users
earlier, and the riskiest system-changing code comes last with the most tests.

## Risks

| # | Risk | Impact | Mitigation |
|---|---|---|---|
| U1 | **Upstream may not accept the PRs** (no outside PR has ever been merged; maintainers' priorities unknown) | Work lives only in a fork; users must install the fork, which replaces the official module of the same name | Ask maintainers before Phase 1 code (with your approval); keep PRs small and in upstream style; fork remains usable on its own |
| U2 | Fork drifts from upstream | Merge conflicts | Rebase each phase; touch MM2 code as little as possible |
| R1 | Postfix interplay of Virtualmin virtual-alias domains and Mailman's `relay_domains` / `alias_domain` maps | Mail loss | Phase 2 VM proof before automatic merge ships |
| R2 | Debian `mailman3` marked for autoremoval from Debian testing; maintainers request help | Future Debian 14 may lack packages | Stable releases unaffected; revisit at Debian 14 |
| R3 | Version spread (Core 3.3.8 vs 3.3.10, Postorius 1.3.8–1.3.13) | Settings/URLs differ | Version gating, VM tests per OS |
| R4 | dbconfig-common/debconf prompts and SQLite default | Installer hang / wrong DB | Preseed; Phase 7 VM proof |
| R5 | Distro `mailman3.service` orders after MariaDB, not PostgreSQL | Boot ordering | systemd drop-in |
| R6 | Ubuntu 26.04 Python 3.14 > upstream's stated 3.13 | Runtime issues | Keep "not yet tested" until tests pass |
| R7 | A security issue in the published plugin | Exposure for current users | Reported privately; public details only after the maintainers have fixed or agreed |

## Open decisions for the project owner

* **Q1** May I contact the Virtualmin maintainers (GitHub issue or forum post) to propose this work, and report a security issue privately to them? Both are messages sent outside the project, so I will only do them with your OK.
* **Q2** OS scope: drop Ubuntu 22.04, add Ubuntu 26.04 as candidate (recommended).
* **Q3** Repository: push the fork to `chauhansazad/vm_mailman` (recommended) or `chauhansazad/vpms`? A GitHub "fork" of `virtualmin/virtualmin-mailman` is an alternative that makes upstream PRs simplest.
* **Q4** Test VM: can you provide a disposable Debian 13 + Virtualmin server, or should I only write provisioning scripts?
