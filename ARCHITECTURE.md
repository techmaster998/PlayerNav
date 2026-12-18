# PlayerNav architecture (planning)

PlayerNav is a **Windower 4 / Final Fantasy XI** addon. The initial repository contains no implementation yet; this document records our proposed structure, not functionality already delivered.

## Boundaries

- **Bootstrap (`PlayerNav.lua`)**: Owns startup/shutdown, event registration, and module lifecycle. Keep it small.
- **Config (`config/`)**: Settings and safe defaults; do not hard-code player-specific configuration.
- **Core (`core/`)**: Shared state, logging, error isolation, and command dispatch.
- **Modules (`modules/`)**: Independent, opt-in features with explicit interfaces:
  - `quiet`: coordinates suppression of addon chat/status output as needed, without hiding errors silently.
  - `target`: resolves player names and tracks a target; does not move the player.
  - `navigation`: computes and follows geometry-aware paths; depends on a validated navigation backend.
  - `party`: party-specific coordination and state; does not own navigation.
  - `autoattack`: integration adapter, used only when AutoAttack is installed and its interface is known.
- **Data (`data/`)**: Zone/geometry/nav data and its provenance/version, not mixed with business logic.
- **Tests (`tests/`)**: Offline sanity checks for state transitions, route planning, and adapters.

## Suggested dependency flow

`PlayerNav.lua` → core/config → independent modules → optional integration adapters.

No direct cyclic imports between modules. Each module should expose `init(context)` and `shutdown()` (or the final Windower-compatible equivalent); the context supplies shared services rather than globals. Only the bootstrap should directly coordinate module lifecycle.

## Implementation phases

1. Validate Windower 4 APIs and existing AutoAttack integration; document exact behavior and constraints.
2. Add a minimal **loadable scaffold** (`PlayerNav.lua`, `.xml`, config and core) with safe event lifecycle and no movement automation.
3. Implement the **quiet** subsystem and its commands/settings independently.
4. Implement player lookup and target selection with graceful handling of missing/out-of-zone players.
5. Add zone/geometry-based navigation with path validity checks and abort/safety controls.
6. Add party coordination and optional AutoAttack adapter; test failures, reloads and addon absence.
7. Package with Windower-compatible update distribution. GitHub hosting alone does not guarantee automatic updates through every addon manager.

## Safety and reliability

- Keep navigation opt-in, cancellable and bounded by explicit player intent.
- Fail closed on missing geometry, stale targets, unknown zones, and missing dependencies.
- Do not equate quiet output with suppressed diagnostics: errors remain diagnosable.
- Avoid silently invoking AutoAttack when it is not available or when an API contract has not been verified.
- Favor small, reviewable patches and preserve a working baseline at each step.
