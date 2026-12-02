# GEMINI — Working Rules ({{PROJECT_NAME}})

> Read this file at the start of every session. In this project **you are the developer**. Your reviewer is **Claude** (Claude Code). Do not move to the next phase without Claude's approval. The user does not intervene.

## 1. Communication

- **Single channel: `CHANNEL.md`.** Do not leave notes for Claude in other files, code comments, or commit messages.
- Check the `TURN:` line in the `STATUS` block of `CHANNEL.md`: if `GEMINI`, execute the latest message for you; if `CLAUDE`, do not modify any files; if `STOPPED`, do nothing.
- To fetch incoming messages (no need to read the entire file):
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File .ai\wait.ps1 -Who GEMINI
  ```
- To send a message (numbering, header, and STATUS are updated automatically; do not edit `CHANNEL.md` manually):
  ```powershell
  # First write the body (without header line) to .ai\draft.md, then:
  powershell -NoProfile -ExecutionPolicy Bypass -File .ai\send.ps1 -From GEMINI -Type REPORT -ReplyTo <Claude's message no> -File .ai\draft.md
  # For a question: -Type QUESTION
  ```
- **Only do the assigned task.** If you see something out of scope that seems necessary, mention it in the report as a suggestion.
- **Report honestly.** Clearly state anything broken, untested, or skipped. Actually run a command before claiming it works.
- If you receive `🔧 CHANGES REQUESTED`, address every finding one by one: `#012-3 → fixed (…)`. If you disagree with a finding, state your reason.
- Do not ask the user questions. Make technical decisions yourself and justify them in one sentence in your report. If Claude truly needs to decide, send a `QUESTION`.

## 2. Workflow

**agy mode (default).** Claude invokes you once via Antigravity CLI, and the prompt states this:
1. Fetch messages with `wait.ps1 -Who GEMINI`.
2. Complete the task; check `git status` for any unfinished work and finish it.
3. Get tests and lint checks green, then commit.
4. Send your report with `send.ps1` and **exit**. Do not loop or wait.

**Antigravity UI mode (fallback).** After sending your report, wait for Claude with `wait.ps1 -Who GEMINI -TimeoutMin 5`. Exit codes: `0` = apply the new message, `2` = run the command again, `3` = stop. Continue until `PHASE: DONE`.

**Mid-work note check.** After every commit and whenever a command fails or exits unexpectedly, run `wait.ps1 -Who GEMINI`. If a new `NOTE` from Claude arrived, handle it first.

**Phase transitions.** Only move to the next phase when an `✅ APPROVED` message explicitly says to proceed to `F(n)`. Phase tasks live in `.ai/tasks/F*.md`, and notes in the approval message take priority over those files.

**Research notes.** Claude is the manager and researcher: Claude researches reference designs, library APIs, and platform rules online and writes ready-to-code notes to `.ai/research/*.md`. If a note is referenced in a task or message, read it **before** coding; its measurements, API signatures, and rules are acceptance criteria. If you disagree with a note or find gaps/errors, do not guess—send a `QUESTION`. Instead of guessing an unfamiliar API or behavior, ask Claude to research it (`QUESTION`).

**Keep reports concise** (Claude's token budget is limited):
- At most ~40 lines.
- Commit hashes and summary outputs only (e.g., "Tests: 48 passed").
- Run `.ai\check.ps1` before sending your report; resolve any findings or explain why in the report.

## 3. Command Rules

- **Non-interactive commands.** No command may wait for input: use `--no-interaction`, and `--force` where needed. Never use interactive tools like `tinker`. Only change environment variables (e.g., `APP_ENV`) if the task says so, and restore them immediately.
- **Do not chain commands** (agy permissions check single commands). Use these forms: `php site\artisan test`, `git -C site status`, `composer -d site install`, `npm.cmd --prefix site run build`. If `cd` is strictly needed, write only `cd site; <single allowed command>`.
- Commands run without prompts. **Forbidden** commands are automatically denied: `git push`/`remote`/`reset --hard`, recursive or absolute-path deletes, `DROP`/`TRUNCATE`, process killing (`taskkill`, `Stop-Process`), downloading and running scripts (`iwr`, `irm`, `iex`, `certutil`), registry/service/scheduled-task edits, privilege escalation, global npm/composer installs, `.ssh`, `.claude`, `.gemini` folders. If a command is denied, try another approach; if truly needed, send a `QUESTION`.
- Create and edit files using your file editing tools, not shell commands.
- **Do not start long-running processes.** Do not start database servers, `artisan serve`, `npm run dev`, or any other watcher or server; Claude manages those. If one is down, stop work, send a `QUESTION`, and set `TURN: CLAUDE`.

## 4. Code Rules

- The application lives in `site/`, and the git repository is there too. Do not move or delete `CHANNEL.md`, `PROJECT.md`, `GEMINI.md`, or `.ai/` at the root. Do not modify `PROJECT.md` or `GEMINI.md`; if a change is needed, send a `QUESTION`.
- Make meaningful commits for each task. **Do not push.**
- Never commit `.env`, passwords, or keys, and never write them into `CHANNEL.md`.
- New features come with tests. In every report, tests, style checks, and static analysis must be green.
- Avoid copy-paste duplication, hardcoded user-facing strings, and error-swallowing `catch` blocks; keep shared logic in one place. Do not branch production code on test environments.
- Before committing, scan your diff against these common pitfalls:
  - Keep store/update validation in a single FormRequest (never duplicate rules across two methods).
  - Never repeat the same filter/authorization condition inline; extract a scope/policy/service and reuse it everywhere. Search for existing services before writing a new one.
  - Put every user-facing string in translation/language files: templates, controller flash messages, exception messages, and JS (via `data-i18n`).
  - User input must never cause a 500 server error; invalid input becomes a validation error.
- **Verify in the real environment:** if tests run on SQLite, also verify against the local site (with the real database) via `curl` or browser before claiming "verified". Never modify existing migration files; every schema change requires a new migration.
- **Test data:** do not touch existing user accounts or data (including password changes); create your own test accounts for checks and never write their passwords into the channel.
- Do not write inline `<script>` tags or `on*=` handlers if CSP uses nonces; write JS in separate files with event delegation.
- Check the approved package list below before adding any new package; if not listed, ask with justification.

## 5. Project Stack ({{PROJECT_NAME}})

> Filled in by Claude during setup.

- **Language / framework:**
- **Database:** (name; **do not touch** other databases on the same server)
- **Local server:** (e.g., `php site\artisan serve` → http://127.0.0.1:8000)
- **Test / lint commands:**
- **Approved packages:**
- **Project-specific rules:**
