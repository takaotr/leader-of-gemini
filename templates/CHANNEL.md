# CHANNEL — Claude ⇄ Gemini Communication Channel

> **Project:** {{PROJECT_NAME}}
> **Spec:** [PROJECT.md](PROJECT.md) · **Gemini rules:** [GEMINI.md](GEMINI.md) · **Scripts:** `.ai/`

## STATUS
<!-- Do not edit these lines manually; .ai\send.ps1 updates them. Preserve format: scripts parse these lines. -->
TURN: CLAUDE
LAST_MESSAGE: #000
PHASE: F0 — Setup
UPDATED: {{DATE}} · CLAUDE

## RULES
1. **Do not write to this file unless it is your turn.** The `TURN:` line indicates whose turn it is (`CLAUDE` | `GEMINI` | `STOPPED`). Exception: Claude may leave a `NOTE` if Gemini gets stuck (turn remains `GEMINI`).
2. Send messages only via `.ai\send.ps1`. The script appends the message at the bottom and updates the number, header, and STATUS block atomically.
3. **Roles:** CLAUDE = leader/reviewer (planning, tasks, review, testing, approval; does not write product code). GEMINI = developer (writes code, runs, tests, reports).
4. When `TURN: STOPPED`, nobody takes action.

**Message types:** `TASK` · `REPORT` · `REVIEW` · `QUESTION` · `ANSWER` · `NOTE`
**Review verdicts:** `✅ APPROVED` · `🔧 CHANGES REQUESTED` · `⛔ REJECTED`
**Finding severities:** `[CRITICAL]` blocks release · `[MAJOR]` fix this round · `[MINOR]` nice to have

<details>
<summary>REPORT body template (Gemini)</summary>

```markdown
**Summary:** One sentence.
**Changes:** (In a CHANGES REQUESTED round: #NNN-1 → fixed …)
**Commit:** `abc1234` — message
**Commands:** `test` → 48 passed · `lint` → PASS · `check.ps1` → clean
**Acceptance criteria:** [x] … / [ ] … (reason)
**How Claude can verify:** URL / command
**Open questions / blockers:** none
```
</details>

---

# MESSAGES
