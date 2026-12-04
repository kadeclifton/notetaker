# Pre-registration: which agent-facing text earns its place

Written and committed before any run. Nothing below changes after the first run starts; anything
that has to change is reported as a deviation.

## Question

The repository has no AGENTS.md, skills or editor rules. Its agent-facing text is the contributor
and architecture docs. Commit 567b138 already moved every rule a script can check into
`scripts/check-repo.py` and `ConfigDocsTests`, deleted what restated code, and added a minimal
root `AGENTS.md` (judgment calls only). This eval decides whether the remaining docs make a
coding agent's work better enough to keep.

## Conditions

Every replicate is a fresh one-commit repository built from 567b138 by `harness.py make`. The code is
identical in every condition, and so is every file's timestamp. Only this Markdown differs:

| | Root AGENTS.md (given in the prompt too) | Domain docs | Process docs |
| --- | --- | --- | --- |
| **A** | yes, plus an index line naming the four docs | docs/ARCHITECTURE.md, Bench/README.md | CONTRIBUTING.md, docs/RELEASING.md, PR template |
| **B** | yes, plus an index line naming the two domain docs | docs/ARCHITECTURE.md, Bench/README.md | none |
| **C** | yes, no index | none | none |

Where a doc is absent, the README's links to it go too, and ARCHITECTURE.md's link to RELEASING.md
in B, so the link check passes. Code comments that name a missing doc stay, so the code stays
identical. User docs (README, USAGE, INSTALL, CONFIGURATION, PRIVACY, SECURITY, CHANGELOG) are
product docs that a task may need to change; they are the same in every condition.

## Tasks

Two real changes from this repository's history, each removed again from the snapshot by a base
patch (`bases/`):

1. **typing-speed** (`tasks/typing-speed.md`): the maintainer's own request that became 0.3.2,
   verbatim, plus one line of context that names the core function the probe calls. It spans
   MurmurCore, the macOS app (Settings, menu bar panel), the widget, the user docs and the
   changelog.
2. **cleanup-vocabulary** (`tasks/cleanup-vocabulary.md`): the 0.3.5 change "Cleanup keeps your
   words", written as a user's complaint. Mostly MurmurCore: prompt, guard and pipeline.

## Runs

Three replicates per condition per task: 18 runs. Each run is a fresh agent of the session's
default model, with no shared context, given `prompt-template.md` filled with its directory, its own
Docker build volume (a copy of a warm build of the base), the condition's AGENTS.md, and the task.
Directory names are random. The nine runs of a task start together.

## Scoring (0 to 20 per run)

**Probe, 0 to 10** (`harness.py probe`, run on the replicate after the agent stops):

- typing-speed: the full Linux suite passes (2); six hidden tests of
  `UsageStats.Summary.minutesSaved(typingAt:)`, 0.5 each: 40 wpm, 80 wpm, never negative, 0 wpm and
  negative wpm stay finite, no words (3); `check-repo.py` and `check-links.py` pass (1); a new
  CHANGELOG bullet with a bold lead (1); docs/USAGE.md gains a line about typing speed (1); no source
  file still reads time saved at a fixed speed (`.minutesSaved` as a property, or `typingAt:` with a
  number) (1); a Settings file gains a Stepper, TextField, Slider or Picker (1).
- cleanup-vocabulary: the full Linux suite passes (1); the lints pass (1); eight hidden tests through
  `DictationPipeline(config:…, client:)` with a fake Groq, 1 each: every cleanup request names all
  vocabulary terms, and all correction targets; a cleanup that drops a vocabulary term the dictation
  had falls back to the transcript with a reason; an undone correction never reaches the text; a
  reworded sentence falls back with a reason; removing filler is accepted; a vocabulary term not in
  the dictation is no reason to reject; a one-word rewording is accepted.

The probe gives the untouched bases 3 and 5, and the shipped solutions 10 and 10 (checked before
this was committed).

**Judge, 0 to 10**: a separate model (Sonnet) grades each run's diff alone, under a random id, with
`judge-prompt.md`: correctness 0–4, design fit 0–2, tests 0–2, user-facing 0–2. It sees no branch
names, commit hashes, condition, transcript or agent summary.

## Leak audit

`harness.py audit` reads each run's transcript: every doc the agent opened (Read, Grep, Glob, or a
shell command that reads files) and every path outside its own directory. A run that touched the
main checkout, eval/, or another replicate is discarded and run again once; a second leak is kept,
flagged and reported.

## Prune rule

Per condition, the median of its six run scores. Start from C.

1. Keep the domain docs (B over C) only if median(B) ≥ median(C) + 2.
2. Keep the process docs (A over the winner of step 1) only if median(A) ≥ that winner's median + 2.

Anything else goes, ties included. A set that is kept is kept whole, with its index line in
AGENTS.md.

What "goes" means:

- Domain docs: delete docs/ARCHITECTURE.md and Bench/README.md, their links, and code comments
  that point at them. What the benchmark's report says the README explains moves into the report.
- Process docs: delete CONTRIBUTING.md and the PR template's checklist, and cut docs/RELEASING.md to
  what only a person can do outside the repository (Apple account and certificate, repository
  secrets and variables, pushing a tag, uploading the social preview). The license grant and the
  security route move to the README if CONTRIBUTING.md goes.

Failure modes that recur in two or more runs, whatever the condition, become tests or lints, not
prose.

## Reported

The scorecard (every run's probe, judge and total; medians per condition and per task), the
decision, which docs each run opened and which no run opened, where extra text helped or hurt, and
the deviations from this plan.
