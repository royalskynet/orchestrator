# od / Devin paired executor benchmark (P0 skeleton)

Purpose: prepare paired, pinned tasks for evaluating whether the free `ds-claude` + `dcq contract` + `wo-verify` lane can replace Devin CLI as an implementation executor.

Resolved entry-point drift: the implementation lane is `scripts/ds-dispatch.sh` (`dcq contract`); read-only is `dcq ask`. `ds-run.sh` is only the direct/review helper, not the primary execution entry.

Current status: 僅 S 規模骨架，非 #41 完成 — harness skeleton only. It prepares S tasks from a local checkout of `Aider-AI/polyglot-benchmark`; M/L replay tasks, measured runs, threshold calculations, and the final replacement verdict are still pending. This file is not completion evidence for issue #41.

Rules:
- `Aider-AI/polyglot-benchmark` has no upstream license; keep it local and do not commit exercise content.
- Set `AIDER_POLYGLOT_ROOT` to the local checkout. Default: `/tmp/aider-polyglot-benchmark`.
- Hidden `.meta` and `node_modules` are not copied. JavaScript `xtest` entries are activated so both arms face the same full pinned acceptance.
- Each generated task contains `task/SPEC.md`, `task/scope.txt`, `task/verify.sh`, and `task/devin-prompt.md`. The two arms must use the same acceptance command.
- `--negative` deliberately breaks the implementation; its verifier must fail. A verifier that passes the negative control has no discriminatory power.
- Fixed S manifest: `tasks-s.tsv`, selected with Python `random.Random(41)` from sorted practice slugs. Pin the list; do not re-randomize after measurement starts.
- Use one-shot worktrees for every measured arm. No Docker, no paid measurement models, no observability platform, no agent-loop rewrite.

Example:

```sh
bench/od-devin/prepare-s-task.sh python beer-song /tmp/bench-task --negative
! /tmp/bench-task/task/verify.sh
```
