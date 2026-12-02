---
name: remove-google-account
description: Remove a saved local Google account profile for Gemini (Antigravity CLI "agy"). Use ONLY when the user runs /remove-google-account or explicitly asks to remove a saved Gemini Google account.
---

# /remove-google-account

Removes one of the saved local Google account profiles. Talk to the user in their language. Run commands using the **PowerShell tool**.

## Steps

1. **List saved profiles:**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\account.ps1" list
   ```
   If the output says `"No saved profiles"`, inform the user and stop.
2. **Determine which profile to remove:**
   - If the user passed an email or list number with the command (e.g., `/remove-google-account 2`), use it directly.
   - Otherwise ask with `AskUserQuestion` (in the user's language):
     - **If 4 or fewer profiles:** present the profiles as options.
     - **If more than 4 profiles:** display the numbered list and ask for the number of the profile to remove.
3. **Remove the profile:**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\account.ps1" remove -Name "<label_or_number>"
   ```
   If removing the active profile while `agy` is running, the script rejects it; tell the user to wait for `agy` to finish.
4. **Report the result (in the user's language):**
   - Summarize the output (`REMOVED: ...`).
   - If the last profile was removed (`remaining: 0` or `WARNING: agy signed out`), suggest using `/add-google-account` to sign in again.
   - Add a one-line note: this only removes the credential on this machine; to revoke Google-side access, visit `https://myaccount.google.com/permissions`.
