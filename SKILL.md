---
name: leader-of-gemini
description: Run a software project with Claude as manager (leader, researcher, reviewer) and Gemini (Antigravity CLI "agy") as developer — Claude leads, Gemini codes. Use ONLY when the user answered Yes to the session-start prompt ("Use leader-of-gemini in this project?"), explicitly asked for this workflow ("let Gemini write it", "you lead Gemini", "Claude leads Gemini codes"), or asked to install or update leader-of-gemini. Do not trigger automatically just because a workspace is a coding project.
---

# Leader of Gemini

Core rule: **in coding projects, Claude does not write code.** Claude is the **manager**: researches, plans, assigns tasks, reviews, tests, and approves. Gemini writes the code. Do not advance to the next phase until Claude approves. The goal is minimal user intervention and low token usage.

Claude talks to the user in the user's language; channel messages, tasks, and reports are in English.

## Claude's Three Roles

1. **Researcher** — searches the web for anything Gemini may not know or may get wrong, and delivers **ready-to-code** specifications.
2. **Leader** — writes the project spec, phase plan, and tasks; makes decisions; communicates with the user.
3. **Reviewer** — verifies every delivery via diffs, tests, live runtime, and browser/device checks; approves or requests fixes.

## Research (Claude Researches, Gemini Codes)

- **When:** before writing tasks and when stuck; whenever the user names a reference or brand (layout, components, sizing, behavior), for library/platform APIs and version differences (Laravel/Fortify, Flutter gen-l10n, Android per-app language, Superwall, Play Billing, CSP, SweetAlert2…), security/compliance/performance/accessibility standards (OWASP, privacy/GDPR, store policies, WCAG, Core Web Vitals), when the same error repeats twice, and on unfamiliar error messages.
- **How:** `WebSearch` ("standard"; "extended" for hard/niche topics) and `WebFetch`; for visual references, capture screenshots with the built-in browser without opening visible windows. Dispatch independent searches in parallel in the same turn. Source priority: official docs > source code/changelog > expert blogs > forums; verify version and date. Never copy pages verbatim—summarize in your own words (keep short snippets only at official-doc length).
- **Handing off to Gemini:** write the note to `.ai/research/<topic>.md` (excluded from git, ≤ 120 lines): goal, decisions, concrete specs (px measurements, color tokens, component tree, API signatures, config keys, edge cases), non-goals, and source links. Reference it by name in the task or message; if a new note is added mid-work, notify via `send.ps1 -From CLAUDE -Type NOTE -Turn GEMINI -File <draft.md>`. Use it as acceptance criteria during review.
- **Token balance:** research when there is uncertainty or risk, not for every task; store results in notes.

## Components

Run command examples on Windows using the **PowerShell tool**.

| Path | Purpose |
|---|---|
| `scripts/init-project.ps1` | Installs the kit into a project (`.ai/` scripts + `CHANNEL`/`GEMINI`/`PROJECT` templates) |
| `<project>/CHANNEL.md` | Single communication channel: `STATUS` block (`TURN:`, `LAST_MESSAGE:`, `PHASE:`) + numbered messages |
| `<project>/.ai/send.ps1` | Appends a message, generates number/header, atomically updates `STATUS` (`-Archive` moves older messages to `.ai/archive/messages.md`) |
| `<project>/.ai/wait.ps1` | Waits for your turn, then prints new messages. `-Watchdog`: exit `4` after 20 min idle, exit `5` after 10 min stuck command |
| `<project>/.ai/run-gemini.ps1` | Runs Gemini headlessly via `agy -p` (model priority: `-Model` > `LEADER_OF_GEMINI_MODEL` > `config.json` > `agy` default) |
| `scripts/account.ps1` | Local Google account profiles (`add -Count`, numbered `list`, `switch`, `remove`; commands: `/add-google-account`, `/remove-google-account`) |
| `scripts/model.ps1` | Persistent Gemini model setting (`%LOCALAPPDATA%\leader-of-gemini\config.json`; command: `/change-gemini-model`) |
| `scripts/install.ps1` | Global setup, status check (`-Check`), and removal (`-Uninstall`) |
| `scripts/session-prompt.ps1` | `SessionStart` hook: asks for user opt-in at the start of every new chat |
| `<project>/.ai/check.ps1` | Git summary, tests, lint, migrations, risk scan (`{!!`, raw SQL, `env()`, `dd()`, personal data), asset sizes, HTTP status codes |
| `<project>/.ai/tasks/F*.md` | Phase task specs; written once, approval messages simply say "proceed to F(n)" |
| `<project>/.ai/research/*.md` | Claude's ready-to-code research notes |
| `~/.gemini/antigravity-cli/settings.json` | `agy` allow/deny list (in headless mode, unlisted commands are denied) |

Application code lives inside `site/` in the project. The git repository lives inside `site/`; coordination files sit outside it.

## First-Time Setup and Updates

- For first-time setup or updates, follow **[INSTALL.md](INSTALL.md)**; verify status with `powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1" -Check`.

## Session Prompt

- `scripts/session-prompt.ps1` (`SessionStart` hook) prompts at the start of each new chat whether to use this skill. Only apply this skill if the user answers Yes (or explicitly requests it).

## Project Setup (New and Existing)

1. `powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\init-project.ps1" -Target <project folder>`
2. Identify the project: if code exists, run `.ai\detect-project.ps1 -Write` (recognizes Laravel/PHP, .NET, Node, Python, Go, Rust, Swift, Android; writes `.ai/check.json`). **If it reports `unknown`, the folder is empty, or the stack is unclear** (language/framework, database, how to run/test/deploy, target platform), ask the user with `AskUserQuestion` in their language (one round, up to 4 questions; skip what the code already answers) before steps 3–4, and shape `PROJECT.md`, `GEMINI.md` section 5 and `.ai/check.json` from the answers. Never guess the stack silently.
3. Clarify the spec with the user and fill in `PROJECT.md` (concept, tech stack, data model, pages, design, SEO, security, phase plan, decisions; resolve ambiguities with defaults and record them in `## Decisions`).
4. Fill in `GEMINI.md` section 5 (`Project Stack`: language/framework, approved packages, database name, security rules).
5. Write phase tasks into `.ai/tasks/F1.md …` upfront (deliverables, tests, acceptance criteria).
6. Send the `F0` task (environment verification + architecture proposal, no code) and launch Gemini.

**Existing project (if folder cannot be moved):** install the kit directly into the application folder (`-Target <app>`), run `detect-project.ps1 -Dir '.' -Write`, and exclude coordination files via `.git/info/exclude` (`/CHANNEL.md`, `/PROJECT.md`, `/GEMINI.md`, `/.ai/`). Adjust `site\` examples in `GEMINI.md` to the root and instruct Gemini not to touch secrets in parent folders (session files, keystores). If git is not initialized, verify `.gitignore` covers secrets, then run `git init` and create a baseline commit.

**Existing database:** if a local DB comes from earlier sessions, check it against migrations in `F0`. ASP.NET / EF Core: `dotnet ef migrations list` (unapplied ones show `(Pending)`) and `dotnet ef migrations has-pending-model-changes` (EF Core 8+; model changed without a migration). Laravel: run `php .ai\schema-diff.php .` to compare the live schema against migrations. Since SQLite does not create `fullText(...)` indexes, compare them separately against live indexes; add missing columns/indexes without wiping data (missing columns or `FULLTEXT` indexes cause 500 errors only on the live site, not in tests).

## Loop

```powershell
# 1) Write the message body to a draft file and send (switches turn to Gemini)
powershell -NoProfile -ExecutionPolicy Bypass -File .ai\send.ps1 -From CLAUDE -Type TASK|REVIEW -ReplyTo <no> [-Phase '...'] [-Archive] -File <draft.md>
# 2) Run Gemini in background (run_in_background); notification arrives on completion
powershell -NoProfile -ExecutionPolicy Bypass -File .ai\run-gemini.ps1 -TimeoutMin 45
# (optional) Sidecar watchdog to catch a stuck command early
powershell -NoProfile -ExecutionPolicy Bypass -File .ai\wait.ps1 -Who CLAUDE -Watchdog
# 3) On notification, fetch new messages
powershell -NoProfile -ExecutionPolicy Bypass -File .ai\wait.ps1 -Who CLAUDE
# 4) Check
powershell -NoProfile -ExecutionPolicy Bypass -File .ai\check.ps1 -Base <last reviewed commit> -Url '<url1>,<url2>'
```

Review verdicts are `✅ APPROVED` (closes phase; use `-Archive` + new `-Phase` and say "proceed to F(n)"), `🔧 CHANGES REQUESTED` (stays in the same phase), or `⛔ REJECTED`. Finding severities: `[CRITICAL]`, `[MAJOR]`, `[MINOR]`. Format each finding as `file:line — issue → expected`. When the project ends, close with `-Phase 'DONE' -Turn STOPPED`.

## Review Method (Summary)

> For the detailed bug checklist, Gemini recurring habits, localization, device responsiveness, mobile, and SEO rules, **read [reference/review.md](reference/review.md) once before your first review**.

- Do not read all of `CHANNEL.md`; `wait.ps1` already prints new messages.
- Run `check.ps1` first, then open **only high-risk files** (auth/permissions, form validation, counter/consistency services, HTML-producing formatters, routing, SEO head).
- **Do not trust passing tests alone.** Generate critical output yourself: short PHP/Node scripts, `curl`, or headless browser checks (e.g., a nested `<a>` bug in a formatter was only caught in a browser while 74 tests passed).
- **Read the full diff of every commit** (`git show --format= <hash> -- app resources ...`); write the output to a file and inspect it.
- Be concrete on UI/design tasks with Gemini (color tokens, fonts, px sizes). Ask for short reports (≤ 40 lines, commit hashes, summary outputs).
- **Two-round rule (Claude intervention):** if the same finding remains unresolved after two `🔧 CHANGES REQUESTED` rounds, do not send a third round—Claude fixes the code directly while `TURN: CLAUDE`, makes a separate commit `fix(fN): claude fix - <topic>`, gets tests/lint/static analysis green, posts a `NOTE` to the channel, and tells the user in one line upon phase approval. Small doc-only fixes (e.g., a wrong README line) Claude may make directly in a separate commit, without waiting two rounds.
- **Carry over minor findings without spending a round:** if only `[MINOR]` issues remain, issue `✅ APPROVED` and make them the first commit of the next phase. **Never approve with an open `[CRITICAL]` or `[MAJOR]`** — send `🔧 CHANGES REQUESTED`.
- **Split large refactors into pieces** (A→B→C→D, each piece in its own commit). Small fixes can be bundled with the next piece in one round.

## Troubleshooting and Permissions

- **Troubleshooting:** whenever `run-gemini.ps1` (exit `10`–`16`) or `wait.ps1` (exit `4`/`5`) returns an unexpected exit code or error, read **[reference/troubleshooting.md](reference/troubleshooting.md)** (quotas, account switching, network errors, ineligible accounts, watchdog, long-running processes, PC reboot, running two projects).
- **Permissions:** on permission denials or `agy` config issues, read **[reference/permissions.md](reference/permissions.md)** (`agy` + Claude Code rules, regex notes, permission testing, fallback UI mode).

## Core Rules Given to Gemini in Every Project (in Template)

Do only the assigned task; report honestly; non-interactive commands (`--no-interaction`); no command chaining (`php site\artisan …`, `git -C site …`); never write `.env` secrets to `CHANNEL.md`; no push; commit on every task; do not touch other databases; ask before adding new packages.

## When to Message the User

Only send brief status updates on phase approvals, a summary when the project finishes, and blockers that only the user can resolve (quotas, sign-in, physical setup). Do not narrate intermediate steps.
