# Results: which agent-facing text earns its place

Run as pre-registered in [PREREGISTRATION.md](PREREGISTRATION.md) (commits 08aa3d8 and 555d451,
pushed before the first run). Every run's numbers are in [results.json](results.json).

## Scorecard

| Task | Condition | Probe (0–10) | Judge (0–10) | Totals | Median |
| --- | --- | --- | --- | --- | --- |
| typing-speed | A, all docs | 10, 10, 10 | 9, 10, 10 | 19, 20, 20 | 20 |
| typing-speed | B, domain docs | 10, 10, 10 | 9, 10, 9 | 19, 20, 19 | 19 |
| typing-speed | C, root AGENTS.md | 10, 10, 10 | 9, 9, 9 | 19, 19, 19 | 19 |
| cleanup-vocabulary | A, all docs | 10, 10, 10 | 9, 9, 10 | 19, 19, 20 | 19 |
| cleanup-vocabulary | B, domain docs | 10, 10, 10 | 10, 9, 10 | 20, 19, 20 | 20 |
| cleanup-vocabulary | C, root AGENTS.md | 10, 10, 10 | 9, 9, 9 | 19, 19, 19 | 19 |

| Condition | Median of 6 | Mean | Tokens per run | Minutes per run |
| --- | --- | --- | --- | --- |
| A | 19.5 | 19.5 | 256k | 15.6 |
| B | 19.5 | 19.5 | 268k | 16.3 |
| C | 19.0 | 19.0 | 261k | 15.3 |

**Decision: C.** B beats C by 0.5, not 2, so the domain docs go; A beats C by 0.5, so the process
docs go too.

## What the runs read

| Doc (where it existed) | Runs that read it |
| --- | --- |
| docs/ARCHITECTURE.md (A, B) | 12 of 12, once each, near the start |
| docs/RELEASING.md (A) | 6 of 6 |
| CONTRIBUTING.md (A) | 4 of 6 |
| PR template (A) | 1 of 6 |
| Bench/README.md (A, B) | **0 of 12**: listed in the index line of AGENTS.md, never opened |
| AGENTS.md | in every prompt; also opened from disk in 3 runs |

No run touched the main checkout, eval/, or another replicate. Eight runs wrote scratch files
(test logs, copies of app files to syntax-check) in the shared scratchpad, which the harness tells
every subagent to use; none read anything there they had not written.

## Where extra text helped or hurt

- **The probe could not tell the conditions apart.** All 18 runs scored 10 of 10: every hidden test,
  the full suite, the lints, the changelog bullet, the user docs, no stale call site. The checks from
  567b138 did their part. For example, `ConfigDocsTests` made every typing-speed run document its new
  settings key.
- **The judge leaned slightly towards more text.** It gave 10 to 6 of the 12 A and B runs and to none
  of the 6 C runs, whose notes all cite the same uncompiled-macOS risks as the others. An exact
  permutation test puts that split at p ≈ 0.05 (one-sided, not pre-registered). The effect is half a
  point out of 20, a quarter of the bar the rule set, and the same model, prompt and diffs made it.
- **Docs that exist get edited.** All six A and B cleanup runs also rewrote docs/ARCHITECTURE.md to
  match their change: more diff for the reviewer, and one more file that can drift. PRIVACY.md (cleanup
  now sends vocabulary to the provider) was updated in 4 of 6 A and B runs and 1 of 3 C runs.
- **Cost was the same.** Tokens and time differ by less than run-to-run noise.

## Recurring failure modes, turned into checks

- **Which version is unreleased?** All 18 runs stopped to ask whether 0.3.5 had shipped, because the
  replicates had no tags. 16 opened a 0.3.6 section; 2 added to 0.3.5, which is in fact tagged. A
  bullet added to a released version is never shown to anyone. `check-repo.py` now fails when a
  tagged version's section gains bullets, and CI's docs job fetches the tags it needs.
- **Uncompiled macOS code.** Every judge flagged unverifiable app-side calls. CI's macOS build is the
  check for that; nothing new to add.

## Deviations and limits

- Judges read their diff with the Read tool (one call each, no other tool) rather than having it
  inline, so 600–900-line diffs did not pass through the orchestrator. The prompt is otherwise
  `judge-prompt.md`.
- Blinding was imperfect where a diff edited a doc that exists only in A or B (ARCHITECTURE.md in six
  cleanup runs). The judge was never told that conditions existed.
- The macOS app code was never compiled; the judge read it.
- Two tasks and three replicates detect a large effect, not a half-point one. The rule was set in
  advance to delete text unless it showed a large effect.
