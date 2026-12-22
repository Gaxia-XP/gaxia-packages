# Overnight Report — guild text filter, paid random items, Gaxia bundle
Status: PARTIAL · ✅1 merged · ⏸1 waiting for you · ❌0 tests fail because of this work
2026-12-23 00:10 (+07) · branch: report/overnight-2026-12-22-guild-policy · session: 20261222-233352-2307026122
Shutdown: handed to 20261222-232908-2879311160

## Scope
"เริ่มแก้กรองชื่อกิลด์กับเช็กของสุ่มใน gaxia-packages เลย", then "commit push เปิด draft PR เลย" and "merge #22 แล้ว rebuild Gaxia bundle".

## Where it stands
- Merged: https://github.com/Gaxia-XP/gaxia-packages/pull/22 into `master` as `da5617c` (CI green). It first needed `master` merged in: PR 20 had landed and both edited CHANGELOG.md; both entries are kept.
- Waiting for you: the rebuilt bundle `1.0.0+da5617c` (10 files) is **not committed**. It is in the gaxia-rbx-tools worktree `C:\dev\roblox-mcp-worktrees\gaxia-bundle-pr22`, branch `chore/gaxia-bundle-pr22`. It also carries PR 20 (combat playbook). No release, no deploy.

## Checks
✅ gaxia-packages: harness self-test 65/65; run-game with 3 players 0 errors; package catalogue and API pages up to date; type errors equal to master; CI (with the architecture check) green
✅ Bundle: Guild, Loot, Pet, Monetization and Ragdoll sources in payload.rbxm equal master; playbooks identical; server `npm test` on Windows: 1822 pass, 0 fail, 35 skipped
❌ check-playbooks locally: 1 problem, already on master before this work, and CI passes:
   `signals-cleanup-and-timing.md:102: TypeError [LuauSolverV2]: Expected this to be 'nil', but got '(Part) -> ()'`
⚠ Not run: Studio Play, `install_gaxia` with this bundle, the real text filter and PolicyService (Studio does not filter text: this needs a published place)

## Know before you update a game
- Every pet egg counts as a paid random item by default. A game that never sells Coins for Robux should set `EConfig.Set("Pets.PaidEggs", false)`.
- An egg in the world needs a sign with the chances: pets playbook, Step 3.
- Not fixed: Trade does not check `IsPaidItemTradingAllowed`.

## Next step
  $ git -C C:\dev\roblox-mcp-worktrees\gaxia-bundle-pr22 status --short
  → shows the 10 bundle files. Then tell Claude: "commit push เปิด draft PR เลย" for the bundle. `main` has moved since (skills only, no overlap).

## Continue with
- gaxia-skills:cut-release — after the bundle PR is merged, to ship it
