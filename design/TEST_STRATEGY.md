# Test strategy (revised: extend the official plugin)

Rule: **no test ever runs against a production mail server.** Integration and
installer tests run only on disposable VMs/containers and refuse to run unless
`/etc/virtualmin-mailman-test-host` exists (a marker file created by the test
VM provisioning).

## 1. Layers

| Layer | Tooling | Runs where | What |
|---|---|---|---|
| Unit — Perl | `prove t/` with `Test::More`; Webmin stubbed; a small fake Mailman REST server (`HTTP::Daemon`) | CI, any machine | REST client (auth, PATCH/DELETE, errors, pagination), validators, CSV parser (row errors, duplicates, dry-run), Postfix merge on fixture `main.cf` files, escaping, ACL helpers |
| Regression — Mailman 2 | existing behaviour on a Mailman 2 VM where still available, otherwise code-path review | VM | nothing in MM2 branches changes |
| Static | existing `t/all_ok.t` (`Test::Strict`), `perlcritic` on new files only | CI | — |
| Contract | Perl tests against a **real Mailman Core** in a throwaway VM, fixture domain `example.test` | VM | every function in API_SPECIFICATION A |
| Integration (`*-vm.t`, V4 convention) | Perl/py tests driving Virtualmin CLI (`virtualmin create-domain ...`) and plugin CGIs over HTTP with real Webmin sessions | disposable VM | lifecycle hooks, authorisation matrix, UI flows |
| Installer | scripted VM runs (Vagrant/libvirt or cloud snapshots), one per matrix OS | disposable VM | fresh install, re-run idempotency, injected failures, rollback, upgrade, uninstall modes |
| End-to-end mail | swaks/`smtplib` to Postfix on VM | disposable VM | delivery to list, archive arrival, moderation hold, unrelated domain still delivers |

## 2. VM baseline per matrix OS

Fresh OS image → official Virtualmin install script (Grade A) → snapshot
`base`. Variants snapshotted from `base`:

* `existing-mail`: 2 Virtualmin domains with mailboxes, aliases, a forwarding
  alias, custom `main.cf` tweak; known-good delivery test recorded.
* `existing-web-apache` / `existing-web-nginx`: 2 sites with SSL.
* `mailman2-present`, `virtualmin-mailman-present` (conflict detection).

## 3. Required scenarios (spec §20) → test IDs

| Spec item | Test IDs |
|---|---|
| Each supported OS | INST-OS-{deb12,deb13,u2404,u2604} |
| Fresh install | INST-001 |
| Re-run / idempotency | INST-002 (second run reports all steps `skipped`, checksums unchanged) |
| Partial failure | INST-010..015 (kill apt mid-run, break DB, make `postfix check` fail, port 8001 busy, uwsgi start fail) → assert rollback and clean re-run |
| Existing Postfix | PFX-001..005: pre/post `postconf -n` diff contains only our additions; unrelated domains still deliver |
| Existing Apache/Nginx | WEB-001..004: other vhosts return same status/body hash before and after |
| Existing Virtualmin domains | VMN-001 |
| Domain create/remove | VMN-010..014 incl. delete = retain |
| List create/remove | LST-001..010 |
| Member import/export | MEM-001..012 (bad rows, duplicates, dry-run, 10k rows, export round-trip) |
| Moderation | MOD-001..008 |
| Archive delivery and search | ARC-001..004 |
| Service restart | SVC-001..003 |
| Backup and restore | BAK-001..008 incl. restore to second VM with different hostname |
| Upgrade | UPG-001 (Debian 12 → package point release), UPG-002 (plugin version upgrade) |
| Uninstall modes | UNI-001..003; UNI-001 must leave all lists and DBs intact |
| Authorisation boundaries | SEC-AUTHZ-*: matrix {master, reseller, owner A, owner B} × every CGI × {own, foreign} domain |
| CSRF and input validation | SEC-CSRF-*, SEC-VAL-* (fuzz corpus) |
| Command injection / path traversal | SEC-INJ-*, SEC-PATH-* (malicious tarball, `../` names, shell metacharacters in every field) |
| REST exposure | SEC-NET-001: port 8001 not reachable from a second VM |
| Secrets | SEC-SEC-001..003: file modes, `ps` during install shows no secrets, logs grep clean |

## 4. Reproducible commands (to exist from Phase 1)

```
prove t/                          # unit + syntax, no network
MAILMAN_TEST_VM=1 prove t/*-vm.t  # on a disposable VM only
./tests/vm/provision.sh deb13     # build a test VM from a snapshot
```

## 5. Release gate (Phase 8)

All unit/static/contract tests green; installer suite green on every OS marked
**supported**; every SEC-* test green; manual exploratory pass on Authentic
theme; COMPATIBILITY_MATRIX updated with exact tested versions.
