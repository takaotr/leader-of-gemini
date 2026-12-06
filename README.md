# leader-of-gemini

[Türkçe](README.tr.md)

A Claude Code skill where Claude acts as project manager, researcher, and reviewer while Gemini (Antigravity CLI `agy`) writes the code.

## How It Works

```text
  User
   │  (spec & approvals)
   ▼
 Claude Code (Manager / Researcher / Reviewer)
   ├── writes specs & research notes (.ai/research/*.md)
   ├── assigns phase tasks via CHANNEL.md (send.ps1)
   ├── launches Gemini (run-gemini.ps1 ──► agy -p)
   │                                         │
   │                                  Gemini writes code & tests,
   │                                  commits, reports to CHANNEL.md
   │                                         ▼
   └── inspects diff, runs checks (check.ps1), verifies in browser/runtime
       └── ✅ APPROVED (next phase) or 🔧 CHANGES REQUESTED (fix round)
```

## Features

- **Manager / developer loop:** Claude defines specs, phase tasks, and acceptance criteria; Gemini implements, tests, commits, and reports back through a single structured channel (`CHANNEL.md`).
- **Ready-to-code research notes:** Claude researches unfamiliar APIs, library versions, and design specs beforehand into `.ai/research/*.md` so Gemini does not guess.
- **Built-in review tools:** `check.ps1` (diff summary, test/lint/risk checks, asset sizes, HTTP status), `responsive-check.mjs` (responsive Playwright checks), `collage.ps1`, `schema-diff.php`, `text-compare.mjs`, and `detect-project.ps1`.
- **Multi-account quota rotation:** Automatically rotates among your own Google account profiles in Windows Credential Manager when an account hits a quota limit, and waits cleanly when all accounts are cooling down.
- **Network recovery:** If the connection drops mid-run, `run-gemini.ps1` waits for it to return and resumes where Gemini left off.
- **Per-account model fallback:** If the active account does not offer the chosen model, Gemini runs on the closest one that account has and switches back when an account with the chosen model is active again.
- **Per-session activation prompt:** A `SessionStart` hook asks at the beginning of each new chat (in the user's language) whether to use `leader-of-gemini` in that project—it never hijacks unrelated sessions.
- **Permission guardrails:** Configures `agy` with an allow/deny rule set (`templates/agy-settings.json`) and adds the required Claude Code allow rules and hook without overwriting your existing settings.

## Requirements

- **OS:** Windows 10 / 11
- **Tools:** Claude Code, [Antigravity CLI (`agy`)](https://antigravity.google/docs/cli/install) with Google account(s), Git
- **Optional:** Node.js (for responsive/text scripts), PHP (for `schema-diff.php`), Playwright Chromium (`npx -y playwright install chromium`)

## Installation

Paste this single sentence into Claude Code:

```text
Install this skill: https://github.com/takaotr/leader-of-gemini
```

Claude follows [INSTALL.md](INSTALL.md), clones the repository, runs `scripts/install.ps1`, walks you through signing into your Google account(s), and helps you pick a default Gemini model.

To verify an existing installation at any time:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1" -Check
```

## Usage

- Start a new Claude Code chat in your project folder and answer **Yes** to the session prompt (asked in your language, e.g., `"Use leader-of-gemini in this project?"`) — or explicitly ask Claude to lead Gemini on the project.
- Claude initializes `.ai/`, `CHANNEL.md`, `PROJECT.md`, and `GEMINI.md` in the project using `scripts/init-project.ps1` and manages the development loop from there.
- **Updating:**
  ```powershell
  git -C "$HOME\.claude\skills\leader-of-gemini" pull
  powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1"
  ```

## Commands

| Command | Purpose |
|---|---|
| `/add-google-account` | Add one or more Google account profiles for Gemini quota rotation |
| `/remove-google-account` | Remove a saved local Google account profile |
| `/change-gemini-model` | Choose the persistent Gemini model or reset to the `agy` default |

## Configuration

Model resolution priority in `run-gemini.ps1`:

1. `-Model` parameter
2. `LEADER_OF_GEMINI_MODEL` environment variable
3. Persistent setting from `/change-gemini-model` (`%LOCALAPPDATA%\leader-of-gemini\config.json`)
4. `agy` default (no `--model` flag passed)

To inspect available model IDs, run `agy models` (or `model.ps1 list`).

Not every account offers every model. Before each run, `run-gemini.ps1` checks the active account's `agy models` list. If the chosen model is missing, it uses the closest available one: same effort tier, next model family (for example `gemini-4-neon-xhigh` → `gemini-4-hydrogen-xhigh`), and logs a `MODEL:` line. If `agy` still rejects the model, the run is retried once with the `agy` default.

## Security Model

- `agy` runs headless with `toolPermission: "always-proceed"` combined with `permissions.deny` rules in `~/.gemini/antigravity-cli/settings.json`.
- **This setting is global:** after installation, *every* `agy` session on this machine (not only this skill's) runs non-denied commands without asking. The installer backs up the file before changing it (`settings.json.backup-<timestamp>`).
- **This is a guardrail (seatbelt), not a sandbox.** Allowed runtimes such as `php`, `node`, `composer`, `npm`, and `git` operate with your user account's permissions.
- Commit frequently, never place secrets in the repository or `CHANNEL.md`, and consider using a separate Windows user account or VM when working on untrusted codebases.

## Multi-Account Note

- Intended **only for your own Google accounts**.
- Credentials remain inside Windows Credential Manager (`gemini:antigravity` and `agy-account:*`). Switching profiles copies credentials directly between Credential Manager entries—tokens are never written to disk, printed to stdout, or sent over the network.
- Accounts requiring verification are automatically skipped; verify the account in your browser and re-add it with `/add-google-account`.

## Uninstallation

Run the uninstaller to remove this skill's Claude Code permission rules, `SessionStart` hook, and command skills while keeping your other Claude settings and `agy` settings intact:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1" -Uninstall
```

Manual cleanup if desired:
- Remove saved account profiles with `account.ps1 remove -Name <label_or_number>`.
- Delete `$HOME\.claude\skills\leader-of-gemini`.

## Project Structure

```text
SKILL.md                  Core skill workflow
INSTALL.md                Step-by-step installation guide for Claude Code
README.md / README.tr.md  Documentation (EN / TR)
LICENSE                   MIT License
commands/                 Slash command skills (/add-google-account, /remove-google-account, /change-gemini-model)
reference/                Detailed reference guides (review.md, troubleshooting.md, permissions.md)
templates/                Project & agy templates (GEMINI.md, CHANNEL.md, PROJECT.md, agy-settings.json)
scripts/                  Setup, orchestration, account/model, and review scripts
tests/                    Automated test suite (syntax-test.ps1, permission-test.mjs, account-test.ps1, model-test.ps1, install-test.ps1, channel-test.ps1, rotation-test.ps1)
```

## Contributing

Issues and pull requests are welcome at `https://github.com/takaotr/leader-of-gemini`. Before submitting changes, ensure all tests pass:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\syntax-test.ps1
node tests\permission-test.mjs
powershell -NoProfile -ExecutionPolicy Bypass -File tests\account-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\model-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\install-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\channel-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\rotation-test.ps1
```

## License

[MIT](LICENSE)
