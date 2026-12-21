# Vendor jecs as `Gaxia.Jecs` — short design

Date: 2026-12-21 · Status: approved by the owner in chat (option 1) · Size: small change

## Intent and why

Games built on Gaxia (first: Catching in the depth, a wave-defence game on 6 plots that run
their waves independently) may need to update many enemies every frame. Gaxia has no
entity-component-system: `AIService` moves one Humanoid NPC at a time over
PathfindingService, and `Round` runs waves but spawns nothing. jecs (Ukendio/jecs) is a fast
Luau ECS. This change makes it available to game code as `Gaxia.Jecs`, nothing more.

## Goals

- `Gaxia.Jecs` returns the jecs module on server and client, fully typed (autocomplete works).
- It installs as its own package, `Jecs` (Category "Shared utilities"), with no dependencies.
- License and source are recorded like every other vendored library.
- A headless test proves it loads and that a world, a component, `set`/`get` and a query work.

## Non-goals

- No enemy, horde or wave service in Gaxia. The game writes its enemy systems on jecs first;
  reusable parts may come back as a package later.
- No client-side rendering of server entities, no replication of entities.
- No change to `Round`, `AIService` or any other package.

## Anti-goals

- Editing `jecs.luau`. It stays byte-for-byte upstream so updating means replacing one file.
- Making `Jecs` a dependency of any other package.

## Constraints

- Pin jecs **v1.0.15** (released 2026-12-02, MIT). jecs broke its API between 0.x versions
  (0.7 removed the `jecs.World` metatable, 0.8 changed `ChildOf`), so the version is stated in
  the file header comment of the notices and the CHANGELOG, and updates are deliberate.
- Follow `playbooks/framework/change-the-framework.md`: Shared module + `GaxiaPackage` type line
  + `Packages.lua` entry, and every Step 7 check passes.
- jecs is one file, `src/jecs.luau`, about 223 KB.

## Approaches

1. **Vendor the single file as `Shared/Jecs.luau`** (picked). Same pattern as the vendored
   Component and Janitor; ships inside the Gaxia bundle, no Wally step for games.
2. Add it as a Wally dependency (like `Observers`). Rejected: master moved away from Wally for
   shared libraries, and the gaxia-rbx-tools bundle installs `src/` only.
3. Wrap jecs in a Gaxia service with its own API. Rejected for now: no game uses it yet, so any
   wrapper would be guesswork (owner chose the smallest step).

## Decided

- File: `src/ReplicatedStorage/__GaxPkgs/Shared/Jecs.luau`, the upstream v1.0.15 `src/jecs.luau` unchanged.
- Key: `Jecs` in `GaxiaPackage` (`Jecs : typeof(require(script.Shared.Jecs)),`); no `SHARED_KEY_MAP` entry needed.
- Package entry `Jecs` in `Packages.lua`, `Replicated = { "Shared/Jecs" }`, `Requires = {}`.
- `THIRD_PARTY_NOTICES.md`: table row (version, MIT, source URL) and the MIT text.
- `CHANGELOG.md` under Unreleased: `### Added — Jecs`.
- A headless test case under `tools/harness/tests/` that requires `Gaxia.Jecs` on the server
  and checks world/component/set/get/query.

## Left to the builder

- Whether `luau-lsp` reports type errors inside the vendored file, and how the repo's checks
  treat that (the rule "a new file has 0 TypeErrors" may need an ignore like ProfileService).
- Whether `gen-api.mjs` and `check-architecture.mjs` handle a 223 KB third-party file cleanly,
  or need it excluded the way Wally packages are.
- Whether `MANUAL.md` needs a line for the new package, and whether a playbook should mention it.
- Studio play-test (`Gaxia.Jecs` from a server Script and a LocalScript); report NOT RUN if
  Studio is unavailable.
