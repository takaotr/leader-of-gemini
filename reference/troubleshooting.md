# Troubleshooting

> Read this when `run-gemini.ps1` or `wait.ps1` returns an unexpected exit code or error. The core workflow is in [../SKILL.md](../SKILL.md).

## Exit codes and general status

- A notification arrives when `run-gemini.ps1` finishes. The final line of output is `REPORT #NNN sent` or `BLOCKED: …`.
- Exit codes: `10` = not Gemini's turn, `11` = another `agy` run is active, `12` = `agy.exe` not found, `13` = all profiles exhausted and reset exceeds `-QuotaWaitHours`, `14` = invalid model even after one retry with the `agy` default (`agy models` is printed; fix with `/change-gemini-model`, `model.ps1 set`, `-Model`, or `LEADER_OF_GEMINI_MODEL`), `15` = no eligible account (verify in a browser, then run `/add-google-account`), `16` = network still down.
- `jetski: no output produced — a tool required the "command" permission…` → `agy` settings were not loaded and fell back to prompt mode. Check the latest log under `~/.gemini/antigravity-cli/log/` for `failed to load cli settings`. A single invalid key invalidates the entire file. Backup template is in `templates/agy-settings.json`.

## Quotas and account profiles (`account.ps1`, local)

- **Quota (automatic):** if `run-gemini.ps1` sees Google's quota error (`Individual quota reached … Resets in 4h 23m`):
  - Marks the active profile with its reset timestamp (`account.ps1 exhausted`; 5 hours if the message has no duration).
  - Switches to a profile with open quota via `account.ps1 switch` and resumes with `--continue`.
  - If all profiles are exhausted, waits for the earliest reset (up to `-QuotaWaitHours`, default 6 hours). If longer, exits with `13`; notify the user and restart Gemini at reset time with `-Continue`.
- **Ineligible account:** `Eligibility check failed: Your current account is not eligible for Antigravity` → `run-gemini.ps1` marks the active profile ineligible (`account.ps1 ineligible`, shown as `needs verification` in `account.ps1 list`), skips it via `account.ps1 switch`, and retries with the next eligible profile. If no eligible profile remains (or none are saved), it exits with `15` (`BLOCKED: no eligible account - verify the account in the browser, then run /add-google-account`). Verify the account in a browser, then run `/add-google-account` to re-save it and clear the flag.
- **How profiles work:** intended for the user's own paid Google accounts. Each account's `agy` login is stored in a separate Windows Credential Manager entry (`agy-account:<label>`). Switching copies that entry over `gemini:antigravity`; secrets never touch disk, stdout, or the network. The state file `%LOCALAPPDATA%\leader-of-gemini\accounts.json` contains no secrets.
- **Setup (run by Claude):** when the skill is first used in a project and `account.ps1 list` says `No saved profiles`, ask the user via `AskUserQuestion`: *"How many Google accounts do you want to use?"* (options: `1`, `3`, `5`, `10`, or Other).
  - If the answer is greater than 1 and `agy` is not running, start `account.ps1 add -Count (N - 1)` (or `account.ps1 add -Total N` from scratch) in the background; `/add-google-account` adds more later and `/remove-google-account` removes one.
  - The script saves any active session first, then opens a browser login window for each remaining account, auto-capturing the email label from logs. Duplicate sign-ins trigger a retry.
  - Send one message to the user: *"The browser will open N times; sign in with a different account each time."* When finished, briefly summarize `account.ps1 list`.
- **Listing and removing:** `account.ps1 list` prints numbered profiles. `account.ps1 remove -Name <label|number>` deletes a profile (inactive profiles can be removed while `agy` is running; removing the active profile while `agy` runs is rejected; if other profiles exist, it switches to the next open profile first; if it is the last profile, it signs out `agy`; revoke Google-side access at `https://myaccount.google.com/permissions`). Do not switch profiles while `agy` is running.
- Never query Google's internal API to pre-check quota; unpacking tokens or extracting OAuth secrets from `agy.exe` conflicts with keeping everything local and with Google's terms.

## Model selection (`model.ps1`)

- **Persistent setting:** `%LOCALAPPDATA%\leader-of-gemini\config.json` (`{"model": "<id>"}`). `run-gemini.ps1` resolution priority: `-Model` > `$env:LEADER_OF_GEMINI_MODEL` > `config.json` > none (`--model` omitted, `agy` default). Malformed `config.json` is ignored with a warning.
- **Commands:** `model.ps1 list` (numbered), `model.ps1 set -Name <id|number>`, `model.ps1 reset`, `model.ps1 show`. User command: `/change-gemini-model`.
- **`MODEL: <id> on this account (preferred: <id>)`:** the active account does not list the chosen model, so the closest one it has was used (same effort tier, next family). Normal after a switch to an account without that model; no action needed.
- **`invalid model selection` (exit `14`):** `agy` rejected the model and the single retry with the `agy` default also failed → update via `/change-gemini-model` (or `model.ps1 set` / `model.ps1 reset`).

## Network, processes, and recovery

- **Network error (automatic):** if `agy` stops on a connection error (`There was a network issue connecting to the server`, `dial tcp`, `no such host`, `connectex`), `run-gemini.ps1` prints `NETWORK: connection lost`, probes the Google API host every minute, and resumes with `--continue` once it answers (`-NetworkWaitHours`, default 6; `-NetworkMaxRetries`, default 10). No account is marked or switched. Do not use `"retryable":true` to recognize it: quota errors carry the same flag.
- **Exit `16`:** the network did not return in time or kept failing. Check `git status` for unfinished work, test the host (`Invoke-WebRequest https://daily-cloudcode-pa.googleapis.com` → 404 confirms reachability), then re-run with `-Continue`. Message the user only if it persists.
- **Watchdog 4 while waiting:** a quota or network wait also looks idle. If the `run-gemini.ps1` output ends with `QUOTA: waiting` or `NETWORK: connection lost`, leave it running.
- **Watchdog 5 (stuck command):** inspect the process command line (interactive prompt such as a `migrate` confirmation when `APP_ENV=production`, or a DB lock). Terminate the process, post the reason via `send.ps1 -From CLAUDE -Type NOTE -Turn GEMINI -File <draft.md>`, and re-run Gemini.
- Never use `--dangerously-skip-permissions`; Claude Code's safety check ("Create Unsafe Agents") blocks it. Do not attempt to bypass it—ask the user.
- Never run `agy` simultaneously with a Gemini session in the Antigravity desktop app (file conflicts).
- **Running two projects concurrently** (each with its own `.ai/` channel): do not run `agy` in two projects at once—quotas and account switching are shared. Alternate runs: when one project's report arrives, launch the other's pending task while you review the first.
- **Claude starts long-running processes (DB, `artisan serve`)**, not Gemini. If Gemini starts them inside `agy`, `agy` stays open for up to 2 hours at completion ("root agent idle; waiting up to 2h for background task") and the next run returns `exit 11`. If that happens, terminate `agy.exe` (which also stops the child DB process) and restart the DB yourself.
- **After a PC reboot**, before running Gemini:
  1. Start the local database server (e.g., MySQL/PostgreSQL service) and local app server.
  2. Run `git status` to inspect unfinished changes.
  3. Resume Gemini with `-Extra`: `"do not discard changes in the working tree; finish what is incomplete"`.
