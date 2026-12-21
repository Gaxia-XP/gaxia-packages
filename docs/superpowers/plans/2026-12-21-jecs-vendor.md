# Vendor jecs as Gaxia.Jecs Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Game code can `require` Gaxia and use `Gaxia.Jecs` (jecs v1.0.15, unchanged) on server and client, installed as its own package `Jecs`.

**Architecture:** One upstream file copied byte-for-byte into `Shared/`, exposed through the existing Shared-module path of the loader (a `GaxiaPackage` type line, the file name is the key), catalogued in `Packages.lua`, proven by one headless harness case.

**Tech Stack:** Luau, Rojo, Node tools in `tools/`, lune harness (`tools/run-game.mjs`), luau-lsp.

**Spec:** `docs/superpowers/specs/2026-12-21-jecs-vendor-design.md`

## Global Constraints

- Work in `C:\dev\gax-pkg\jecs-wt`, branch `feat/jecs` (no upstream tracking; never push to master).
- jecs **v1.0.15**, file `src/jecs.luau` at that tag: blob SHA `c2cde2af56b423fbc3ad2ae5b163eed02591b733`, 225026 bytes. Never edit it.
- License MIT, source `https://github.com/Ukendio/jecs`.
- Package name and key: `Jecs`, Category `"Shared utilities"`, `Replicated = { "Shared/Jecs" }`, `Requires = {}`.
- No other package may require `Shared/Jecs`.
- Every check in `playbooks/framework/change-the-framework.md` Step 7 passes, with the before/after TypeError rule.

## Review Focus

1. **Line endings / bytes:** a Windows checkout with autocrlf would change the vendored file; expect `git hash-object` of the committed file to equal the pinned SHA (Task 1 Step 3).
2. **Type errors inside jecs:** luau-lsp (old and new solver) may report errors in a 225 KB third-party file; expect them handled by an ignore like ProfileService, not by editing jecs (Task 2 Step 4).
3. **Generated API pages:** `gen-api.mjs` may emit a huge or broken `playbooks/api/Jecs.md` from jecs' own comments; expect a small page or an exclusion (Task 2 Step 2).
4. **Picked install:** a game that installs only `Jecs` must load without other packages (Task 2 Step 3).
5. **Client side:** `Gaxia.Jecs` must work from a LocalScript too, not just server (Task 1 Step 1, client script).

---

### Task 1: Vendor jecs and expose `Gaxia.Jecs`

**Files:**
- Create: `src/ReplicatedStorage/__GaxPkgs/Shared/Jecs.luau` (upstream copy)
- Modify: `src/ReplicatedStorage/__GaxPkgs/init.lua` (one line in `GaxiaPackage`, after `Round`)
- Modify: `src/ServerStorage/__GaxPkgs_Server/Packages.lua` (new entry after `Command`)
- Create: `tools/harness/tests/zj-jecs/expect.json`
- Create: `tools/harness/tests/zj-jecs/game/ServerScriptService/Jecs.server.lua`
- Create: `tools/harness/tests/zj-jecs/game/StarterPlayer/StarterPlayerScripts/Jecs.client.lua`

**Interfaces:**
- Produces: `Gaxia.Jecs` = the jecs module (`jecs.world()`, `world:component()`, `world:entity()`, `world:set(e, c, v)`, `world:get(e, c)`, `world:query(c)` iterable as `for e, v in world:query(c) do`). Check these names against the v1.0.15 file before writing the test.

- [ ] **Step 1: Write the failing harness case `zj-jecs`**

`expect.json`: `"description": "(zj) Gaxia.Jecs loads on server and client; world, component, set/get and query work"`, `"exit": 0`, `"seconds": 10`, `"errorCount": 0`, `"prints": [{ "contains": "[Jecs] server ok" }, { "contains": "[Jecs] client ok" }]`.

Both scripts: `local Gaxia = require(game:GetService("ReplicatedStorage").__GaxPkgs)`, then with `local jecs = Gaxia.Jecs`: make a world, a component `Health`, 3 entities set to 10, 20, 30; assert `world:get(e2, Health) == 20`; query `Health` and assert the count is 3 and the sum is 60. Print `[Jecs] server ok` / `[Jecs] client ok` only when every check passes, else `error` with the failed check.

- [ ] **Step 2: Run it to see it fail**

Run: `node tools/run-game.mjs --self-test`
Expected: the `zj-jecs` case fails (`Gaxia.Jecs` is nil); every other case passes.

- [ ] **Step 3: Add the vendored file and verify its bytes**

Download `https://raw.githubusercontent.com/Ukendio/jecs/v1.0.15/src/jecs.luau` to `Shared/Jecs.luau`. Check `.gitattributes` keeps it LF (add `src/ReplicatedStorage/__GaxPkgs/Shared/Jecs.luau -text` only if needed).
Run: `git hash-object src/ReplicatedStorage/__GaxPkgs/Shared/Jecs.luau`
Expected: `c2cde2af56b423fbc3ad2ae5b163eed02591b733`

- [ ] **Step 4: Expose and catalogue it**

`init.lua`: `	Jecs       : typeof(require(script.Shared.Jecs)),` on one line. `Packages.lua`: `{ Name = "Jecs", Category = "Shared utilities", Description = "Fast entity component system (jecs v1.0.15).", Replicated = { "Shared/Jecs" }, Requires = {} },` in the file's multi-line style. Then `node tools/packages.mjs fix` and `node tools/packages.mjs check`.
Expected: `✓ … catalogue matches the source`.

- [ ] **Step 5: Run the harness to see it pass**

Run: `node tools/run-game.mjs --self-test`
Expected: `self-test: N/N passed`, including `zj-jecs`.

- [ ] **Step 6: Commit**

```bash
git add -- src/ReplicatedStorage/__GaxPkgs/Shared/Jecs.luau src/ReplicatedStorage/__GaxPkgs/init.lua src/ServerStorage/__GaxPkgs_Server/Packages.lua tools/harness/tests/zj-jecs
git commit -m "feat(jecs): vendor jecs v1.0.15 as Gaxia.Jecs" -- <same paths>
```

### Task 2: Notices, docs and the full check run

**Files:**
- Modify: `THIRD_PARTY_NOTICES.md` (table row + `## Ukendio/jecs` MIT section, copied from upstream `LICENSE` at v1.0.15)
- Modify: `CHANGELOG.md` (`## Unreleased` → `### Added — Jecs`: what it is, the pinned version, `Gaxia.Jecs`, that updates replace one file)
- Modify: `MANUAL.md` (one line in the Shared utilities list, Thai, only if such a list exists)
- Generated: `playbooks/api/` (via `gen-api.mjs`)
- Maybe modify: `tools/gen-api.mjs`, `tools/check-architecture.mjs`, the luau-lsp `--ignore` lines in `playbooks/framework/change-the-framework.md` and CI, only as Steps 2 and 4 require

**Interfaces:**
- Consumes: `Shared/Jecs.luau` and package `Jecs` from Task 1.

- [ ] **Step 1: Write the notices, CHANGELOG and MANUAL lines** as listed above.

- [ ] **Step 2: Generate API pages**

Run: `node tools/gen-api.mjs` then `node tools/gen-api.mjs --check`
Expected: `✓ playbooks/api is up to date`, and `playbooks/api/Jecs.md` is a short page (how to get the module + link to upstream docs). If the tool chokes on or floods the page with jecs internals, exclude jecs' internals the way the tool already excludes test files, keeping a short page.

- [ ] **Step 3: Architecture, playbooks and runs**

Run, expecting the result after each:
- `node tools/check-architecture.mjs --complete` → `0 violation(s)` (if jecs trips R1–R3/R8, exempt the vendored file like Wally packages, never edit it)
- `node tools/check-playbooks.mjs --v2` → `0 problem(s)`
- `node tools/run-game.mjs --quiet` → `→ exit 0`
- `node tools/run-game.mjs --quiet --packages Jecs` → `→ exit 0`
- `node tools/check-playbooks.mjs --no-types --run` → `0 problem(s)`

- [ ] **Step 4: Type check before/after**

Follow change-the-framework Step 1.4 on `upstream/master` (baseline) and Step 7 on this branch, both solvers. Expected: no `after` count higher than `before` outside `Jecs.luau`. If `Jecs.luau` has TypeErrors, add `--ignore="**/Jecs.luau"` next to the ProfileService ignore everywhere that line appears (playbook, CI workflow) and note it in CHANGELOG.

- [ ] **Step 5: Studio play-test**

`rojo serve`, Play, a server Script and a LocalScript each print a value read back through `Gaxia.Jecs`; Output has no red errors. Without Studio, report this as NOT RUN.

- [ ] **Step 6: Commit**

```bash
git commit -m "docs(jecs): notices, changelog and API page for Gaxia.Jecs" -- <changed paths>
```
