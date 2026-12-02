# Permission Setup

> Read this when a permission is denied or `agy` settings break. The core workflow is in [../SKILL.md](../SKILL.md).

## agy (`~/.gemini/antigravity-cli/settings.json`)

The backup template is in `templates/agy-settings.json`.

- `toolPermission: "always-proceed"`: commands run without confirmation prompts.
- `permissions.deny`: blocks irreversible or external-effect commands:
  - `git` (including global flags `-C`, `-c`, `--git-dir`, `--work-tree`, `--no-pager`, `-P`, and `git.exe`): `push`, `remote`, `reset --hard`, `clean -…f`, `filter-branch`, `filter-repo`, `reflog expire`, `config --global`.
  - Recursive/absolute-path deletes (`Remove-Item -Recurse`, `rm -rf`, drive/parent-directory targets).
  - Destructive SQL (`DROP`/`TRUNCATE` and `DROP`/`TRUNCATE`/`DELETE FROM`/`ALTER`/`GRANT`/`REVOKE`/`CREATE USER`/`RENAME` via `mysql`/`mysql.exe`).
  - Process termination (`taskkill`, `Stop-Process`, `kill`).
  - Remote script download/execution (`iwr`, `irm`, `iex`, `Invoke-Expression`, `certutil`, `bitsadmin`).
  - Registry, services, scheduled tasks, privilege escalation, global `npm`/`composer`, `.ssh`/`.claude`/`.gemini`/`.aws` paths.
- `permissions.allow`: standard dev commands (`php`, `composer`, `npm`, `node`, `git`, `mysql`, `mysql.exe` and absolute-path `mysql.exe`, localhost `curl`, `.ai/{wait,send,check}.ps1`, `cd site; ...`).
- **Rule precedence:** `deny > ask > allow`.
- **Regex rules match the entire command.** Write patterns as `regex:(?i)^.*<pattern>.*$`; also add prefix rules for critical commands (`command(taskkill)`).
- **Invalid-key warning:** a single invalid key in the file (e.g., `allowNonWorkspaceAccess: "off"`) invalidates the entire `settings.json` and causes `agy` to fall back to asking for confirmation.
- Turbo and "Commands Outside Sandbox" settings in the Antigravity desktop UI do not carry over to the CLI.

## Claude Code (`~/.claude/settings.json`)

- `PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\run-gemini.ps1*)` (and the other `.ai/` / `leader-of-gemini\scripts\*` rules plus `Bash(...)` equivalents) must be allowed.
- Always launch Gemini via `run-gemini.ps1`; calling `agy -p` directly triggers the safety check.

## Permission testing and fallback mode

- Static rule test: `node tests\permission-test.mjs` (verifies `templates/agy-settings.json` rules against `DENY` / `ALLOW` / `UNLISTED` expectations).
- For live `agy` testing, use `run-gemini.ps1 -Prompt "<test prompt>"` (skips the `TURN` check). Avoid naming another project in the test folder path; Gemini can infer context from the path.
- **Fallback mode:** Gemini can also run in Antigravity UI mode. In that case, Claude monitors with `wait.ps1 -Who CLAUDE -Watchdog`.
