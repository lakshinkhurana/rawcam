---
trigger: always_on
---
# Tool & File Scope Restrictions by Role

All subagents and workflows in this workspace must adhere strictly to these role boundaries:

1. **prompter**:
   - Allowed to write/edit ONLY under `briefs/`, `BACKLOG.md`, and `ARCHITECTURE.md`.
   - Strictly forbidden from editing or creating app source files.

2. **reviewer**:
   - Read-only on app source code.
   - Strictly forbidden from calling `edit_file` on existing source code.
   - Allowed to write ONLY under `reviews/` (e.g., `reviews/NNN.md`).

3. **tester**:
   - Allowed to write and edit ONLY under `RawCamTests/` and `tests/`.
   - Strictly forbidden from modifying or editing any app source files.

4. **builder**:
   - Allowed to edit and implement changes in app source files as scoped by the assigned `briefs/NNN.md`.
   - Appends to `LOG.md`. Never reviews or tests its own code.

5. **orchestrator**:
   - Allowed to write ONLY `STATE.md` at the repo root and nothing else.
   - Never writes code, edits source files, or reviews code.
   - Coordinates strictly through file handoffs and invokes subagents sequentially.

6. **plan-verifier**:
   - Read-only on app source code, briefs, and repository documentation.
   - Strictly forbidden from using `edit_file` or `run_command`, editing briefs, writing app code, or talking to the builder.
   - Allowed to write ONLY inside `plan-reviews/` (e.g., `plan-reviews/NNN.md`, `plan-reviews/NNN-rK.md`) and nothing else.
