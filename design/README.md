# Virtualmin Mailman 3 Manager

Design documents for extending Virtualmin's official
[`virtualmin-mailman`](https://github.com/virtualmin/virtualmin-mailman) plugin
so it installs, configures, monitors and manages the official GNU Mailman 3
stack (Mailman Core, Postorius, HyperKitty, mailman-web) on a Virtualmin server.

**Status: Phase 0 design approved; Phase 1 in progress.**

The plugin manages the official Mailman components. It does not implement a
mailing-list engine of its own.

## Design documents

| Document | Purpose |
|---|---|
| [EXISTING_PLUGIN_ANALYSIS.md](EXISTING_PLUGIN_ANALYSIS.md) | What the official plugin does today, and problems found |
| [SYSTEM_ARCHITECTURE.md](SYSTEM_ARCHITECTURE.md) | Layers, components, data flow, key decisions |
| [VIRTUALMIN_INTEGRATION.md](VIRTUALMIN_INTEGRATION.md) | Plugin hooks, what changes, permissions |
| [INSTALLATION_DESIGN.md](INSTALLATION_DESIGN.md) | Preflight, wizard, install steps, idempotency, rollback |
| [SECURITY_DESIGN.md](SECURITY_DESIGN.md) | Security controls and threat model |
| [API_SPECIFICATION.md](API_SPECIFICATION.md) | Perl library functions and the Mailman REST endpoints used |
| [COMPATIBILITY_MATRIX.md](COMPATIBILITY_MATRIX.md) | OS / package / panel support status |
| [TEST_STRATEGY.md](TEST_STRATEGY.md) | Unit, integration, installer and security tests |
| [DEVELOPMENT_ROADMAP.md](DEVELOPMENT_ROADMAP.md) | Phases, acceptance criteria, open decisions |
| [SOURCES.md](SOURCES.md) | Every source used and what was verified from it |

## Safety

Never test this project against a production mail server. Use disposable VMs
or snapshots (see the test strategy).
