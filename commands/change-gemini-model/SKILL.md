---
name: change-gemini-model
description: Change the persistent model used by Gemini (Antigravity CLI "agy"). Use ONLY when the user runs /change-gemini-model or explicitly asks to change the Gemini model; never use it for Claude's own model (which is /model).
---

# /change-gemini-model

Selects the persistent model for Gemini (`agy`) runs or resets to the `agy` default. Talk to the user in their language. Run commands using the **PowerShell tool**.

## Steps

1. **If an argument was given with the command, apply it directly:**
   - If the user provided a model ID or list number (e.g., `/change-gemini-model 2`):
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\model.ps1" set -Name "<id_or_number>"
     ```
   - If the user said `reset` or `default`:
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\model.ps1" reset
     ```
2. **If no argument was given, list available models:**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\model.ps1" list
   ```
3. **Ask for selection with `AskUserQuestion` (in the user's language):**
   - Offer up to **4 options** from the list.
   - If the user wants to **"reset to agy default"** or pick another model ID, they can specify it via **"Other"** (or type `reset`).
4. **Save the selection:**
   - If a model was chosen, run `model.ps1 set -Name "<id_or_number>"`.
   - If resetting to default, run `model.ps1 reset`.
5. **Report the result in one line (in the user's language):**
   State the selected model (or `agy default`) and add: *"Takes effect starting with the next Gemini run."*
