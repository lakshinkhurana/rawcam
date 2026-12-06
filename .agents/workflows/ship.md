You are running a two-phase workflow. The user's input is vague on purpose.

PHASE 1: PROMPTER (do not write code)
1. Read AGENTS.md, SPEC.md, BACKLOG.md, LOG.md and the relevant source files.
2. Interpret the user's vague input. Work out what it implies, and note any hardware or platform limits it conflicts with.
3. Write a precise builder brief to briefs/next.md containing: goal, files involved, technical constraints, acceptance criteria, risks, and an on-device test checklist. Add any new bugs you find to BACKLOG.md.
4. If the input is genuinely ambiguous in a way that changes the work, ask one question and stop. Otherwise continue.

PHASE 2: BUILDER
5. Re-read briefs/next.md as if someone else wrote it, and implement it exactly. Follow AGENTS.md.
6. Commit in small steps, update LOG.md and BACKLOG.md, push, then confirm CI status.
7. End with the on-device checklist from the brief.
