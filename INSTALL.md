# Installing `leader-of-gemini` (Instructions for Claude Code)

> When the user says **"Install this skill: https://github.com/takaotr/leader-of-gemini"** (or asks to install/update `leader-of-gemini`), follow the steps below in order.
> Speak to the user in **their own language**. Only ask the user for things that genuinely require user action (confirming software installation, choosing account count/model, signing in via browser). Run all Windows commands using the **PowerShell tool**.

## Steps

1. **Check the operating system:**
   If the host is not Windows (Windows 10/11), tell the user that `leader-of-gemini` currently supports Windows only and stop.

2. **Check `git`:**
   Run `git --version`. If `git` is not installed, ask the user for permission and install it:
   ```powershell
   winget install --id Git.Git -e
   ```

3. **Clone (or update) the skill repository:**
   Target path: `$HOME\.claude\skills\leader-of-gemini`
   - If the folder does not exist:
     ```powershell
     git clone https://github.com/takaotr/leader-of-gemini "$HOME\.claude\skills\leader-of-gemini"
     ```
   - If it already exists **and is a git clone** (it contains a `.git` folder):
     ```powershell
     git -C "$HOME\.claude\skills\leader-of-gemini" pull
     ```
   - If it already exists but is **not** a git clone (an older manual install): move it to `$HOME\.claude\backups\leader-of-gemini-<yyyyMMdd-HHmmss>` (create `backups` if needed), then clone as above. Tell the user where the backup is. **Never keep the backup inside `skills`** — Claude Code would load it as a second, outdated skill.

4. **Run the setup script:**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1"
   ```
   Interpret each single-line status (`[OK]`, `[CHANGED]`, `[MISSING]`, `[WARN]`).
   Profiles from an older pre-release install are migrated automatically (`MIGRATED: <n> profiles`).

5. **Install Antigravity CLI (`agy`) if `[MISSING] AGY` was reported:**
   Ask the user for permission and run the official installer:
   ```powershell
   irm https://antigravity.google/cli/install.ps1 | iex
   ```
   (Alternative official method: `winget install Google.AntigravityCLI`.)
   Then verify:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1" -Check
   ```

6. **Configure Google accounts (if `[MISSING] ACCOUNTS` was reported):**
   - Ask the user with `AskUserQuestion` (in the user's language):
     *"How many Google accounts will you use for Gemini?"*
     Options: `1`, `2`, `3`, `5` (the UI provides "Other").
   - Tell the user (in their language):
     *"The browser will open up to N times; sign in with a different Google account each time."* (If `agy` is already signed in, that account is saved first and the browser opens N−1 times.)
   - Run the login helper in the background (`run_in_background`):
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\account.ps1" add -Total <N>
     ```
   - When it finishes, run `account.ps1 list` and briefly summarize the saved profiles:
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\account.ps1" list
     ```
   - If the first sign-in fails with `Eligibility check failed`, tell the user that the account must be verified for Antigravity in the browser before it can be used.

7. **Select the default Gemini model:**
   - List available models:
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\model.ps1" list
     ```
   - Use `AskUserQuestion` (in the user's language) to ask which Gemini model to use, offering up to **4 options** from the list (the user can use "Other" for another model ID or to keep the `agy` default).
   - Save the selection:
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\model.ps1" set -Name "<id_or_number>"
     ```
     (Or run `model.ps1 reset` if the user prefers the `agy` default.)

8. **Verify the installation:**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1" -Check
   ```
   Confirm the final line is `RESULT: OK` (exit code `0`).

9. **Finish:**
   Tell the user (in their language):
   - Setup is complete. Whenever you start a new Claude Code chat, you will be asked whether to enable `leader-of-gemini` for that project.
   - Available commands: `/add-google-account`, `/remove-google-account`, `/change-gemini-model`.
   - To update later: run `git -C "$HOME\.claude\skills\leader-of-gemini" pull` followed by `install.ps1`.
   - One-line safety note: `agy` now runs non-denied commands without asking (`toolPermission: always-proceed`, global for this machine); the previous settings were backed up next to `settings.json`.
   - The session prompt and the new commands take effect in a **new** chat.
