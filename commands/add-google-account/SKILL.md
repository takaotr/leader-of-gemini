---
name: add-google-account
description: Add one or more Google account profiles for Gemini (Antigravity CLI "agy") quota rotation. Use ONLY when the user runs /add-google-account or explicitly asks to add a Google account for Gemini.
---

# /add-google-account

Adds new Google account profile(s) for Gemini (`agy`) quota rotation. Talk to the user in their language. Run commands using the **PowerShell tool**.

## Steps

1. **Determine the count:** if the user passed a number with the command (e.g., `/add-google-account 3`), use that as `N`; otherwise `N = 1`.
2. **Check whether `agy` is running:**
   ```powershell
   Get-Process agy -ErrorAction SilentlyContinue
   ```
   If it is running, wait for the active run to finish before starting login.
3. **Send one message to the user (in their language):**
   > "The browser will open N time(s); sign in with a Google account that has not been added yet."
4. **Run in the background (`run_in_background`):**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\account.ps1" add -Count <N>
   ```
5. **Summarize when finished:**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\account.ps1" list
   ```
   Briefly report the output to the user.

## Error handling

- If the output contains **"is already saved"**: tell the user that account is already registered and to sign in with a different account on retry.
- If the output contains **"Eligibility check failed"**: tell the user that the account must be verified for Antigravity in the browser.
