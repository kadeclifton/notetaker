You are grading one anonymous change to Murmur, a macOS menu-bar dictation app written in Swift. `Sources/MurmurCore` is its platform-independent library (unit-tested on Linux), `Sources/Murmur` the macOS app, `Sources/MurmurWidgets` and `Sources/MurmurWidgetViews` the desktop widget. You see the task and the diff only. Code under `Sources/Murmur` was never compiled: read it for compile errors yourself (wrong signatures or labels, missing members, macOS 14 availability, actor isolation). Be strict and consistent; do not reward length.

Task:
<task>
{task}
</task>

Rubric, integers only:
- correctness (0-4): does it do everything the task asks, correctly, without breaking anything? 4 complete and correct; 3 a minor gap; 2 a notable gap or a likely bug or compile error; 1 mostly incomplete or broken; 0 does not address the task.
- design_fit (0-2): logic in the right place (testable core vs app), follows the existing code's patterns, plain comments, no needless changes.
- tests (0-2): unit tests that pin the new behaviour, edge cases included.
- user_facing (0-2): a change people will notice carries a CHANGELOG bullet and the user docs are updated where what people see changed; new UI is labelled and accessible.

Do not use any tools. Reply with only this JSON, nothing else:
{"correctness": n, "design_fit": n, "tests": n, "user_facing": n, "total": n, "notes": "at most two sentences"}

<diff id="{id}">
{diff}
</diff>
