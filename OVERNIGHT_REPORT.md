# Overnight Report — fix the four medium bugs in gaxia-packages
Status: SUCCESS · ✅0 merged · ⏸1 parked (PR 21) · ❌0 tests fail (local)
2026-12-22 · branch: fix/medium-input-bugs (6d9cb8c, on master 63f1a7c) · session: 20261222-233140-261112153
Shutdown: handed to 20261222-232908-2879311160 20261222-232923-113383641 20261222-233352-2307026122 20261222-233925-2053412979

## Scope
"แก้บั๊กระดับกลางทั้ง 4 ข้อ" (fix all four medium bugs)

## Where it stands
- Parked (needs you): https://github.com/Gaxia-XP/gaxia-packages/pull/21
  - Inventory.Remove refuses bad counts; a trade that would not fit under a cap is refused before anything moves;
    Level.AddXP ignores NaN / infinite amounts; Raid.Resolve keeps a longer shield.
  - Why not merged: adds public API (`Item.GetMaxItemCount`) and changes behaviour (a trade at the cap is now refused).
- A first version of the trade fix could create currency; the review caught it and it was replaced before the commit.
- Low-severity items were not touched. List: `C:\dev\gax-pkg\bug-repro-2026-12-22\REPORT.md` (PC only).

## Checks
✅ check-architecture · packages check · gen-api --check · harness self-test 65/65 · 3-player headless boot
✅ check-playbooks --v2 --run on every playbook CI checks
(a TEMPLATE.md error in my local run is expected: CI excludes that file and it is unchanged)
⏳ GitHub CI on PR 21 was still running when this was written
❌ not run: Roblox Studio

## Next step
  $ gh pr checks 21 --repo Gaxia-XP/gaxia-packages
  → if green, merge PR 21; then rebuild the gaxia-rbx-tools bundle when you want games to get it.

## Continue with
- gaxia-skills:cut-release — after the bundle rebuild
- Earlier reports on this branch are in git history (`git log -p OVERNIGHT_REPORT.md`)
