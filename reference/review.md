# Review Details and Checklist

> Read this file once before your first review. The core workflow is in [../SKILL.md](../SKILL.md).

## Bugs tests miss and what to check in diffs

- Mismatch between `id` queried by JS and `id` in the view (e.g., "select all" silently fails).
- Inline `<script>` blocked when CSP nonce tightens.
- `array` vs `database` cache difference: calling `Cache::increment` on a nonexistent key in the database store does not create the key.
- Production code branching on the test driver.
- Locale case folding: e.g., Turkish `mb_strtolower` on dotted capital `I` (`U+0130`) vs DB `turkish_ci` collation does not produce the same match.
- Byte-based `rtrim` corrupts multi-byte characters.
- Text inside `<template>` cannot be read with `textContent` (returns empty; use `template.content` — check this in quote/edit template readers).
- Default SweetAlert2 bundle injects CSS via inline `<style>`, which CSP blocks → import `sweetalert2/dist/sweetalert2.js` + CSS via Vite; allow `style-src-attr 'unsafe-inline'` only for its template `style=""` attributes. Pass messages via `text`/DOM, not `html:` (HTML injection risk).
- Fortify status keys (`two-factor-authentication-enabled`, etc.) and `The provided password was incorrect.` appear raw unless translated → put them in `lang/<locale>.json` + a single mapping.
- Authorization: moderator → admin actions (mute/ban) and "last admin" guards; role-change and moderation permissions must be separate policy methods.
- MySQL boolean `FULLTEXT` queries throw 500 when user input contains only operators (`@@@`, `+-*`) → skip the query if no searchable words remain.

## Gemini's recurring habits

State these upfront in task prompts and check them first during review (repeated across phases in prior projects):
- Duplicating `store`/`update` validation instead of using a single FormRequest.
- Repeating the same visibility/authorization filter inline in 3–5 places.
- Leaving hardcoded UI strings in JS and controllers.
- Rewriting a service that already exists in the project.
- Testing only on SQLite and claiming "verified" without testing in the live runtime environment.
- Changing an existing user account's password to run manual checks.
- Copy-pasting blocks across 3–7 places and writing error-swallowing `catch` blocks.

## Localization tasks

- Gemini may silence an audit tool to "0 findings" using `// l10n-ignore` (excessive ignores hide real UI strings) → always list ignore count and lines; treat unjustified ignores as tool findings.
- An error-mapping helper may be written and used on only one screen while other screens interpolate `e.toString()` into templates (mixed language) → count call sites with `grep`.
- Formatting helpers can retain hardcoded fallback strings (e.g., falling back to a fixed language when `l10n` is null).
- Verify old strings are preserved verbatim with `scripts/text-compare.mjs`.
- In web projects, language parity tests (matching keys across lang files) do not catch strings embedded in templates → require a source-language character scan test in views/JS.

## Docs written by Gemini

Handoff, setup, or architecture docs (`handoff.md`, etc.) may contain nonexistent file/class/key names and wrong behavior → verify every identifier in the doc with `grep`; if fixes are small, Claude corrects them directly.

## Visual checks and device responsiveness

- Perform visual checks during UI phases (screenshot `scale` 0.5).
- **Test the right app:** start local servers on a free port with strict binding (Vite: `--port <free> --strictPort`) and confirm the page `<title>` before testing. Another local app may already answer on a common port (`4173`, `5173`, `8000`) with HTTP 200.
- **Device responsiveness:** run `node .ai\responsive-check.mjs` (default widths `320/375/768/1024/1440` px; loads Playwright from npx cache, runs headless with touch emulation). It reports:
  - horizontal overflow,
  - touch targets narrower than `44x44` (`::after` hit-area expansion is accounted for),
  - form fields with font size `< 16 px` (causes iOS zoom).
- Capture screenshots with `--screens "375:/path"`. Pass login credentials via `CHECK_EMAIL` / `CHECK_PASSWORD` environment variables. In Git Bash use `MSYS_NO_PATHCONV=1`, otherwise `/path` arguments get converted to Windows paths.
- **Do not open a browser window on the user's screen.** The Playwright MCP browser is visible and pops up unexpected windows on the user's screen. Take measurements and screenshots headlessly via `responsive-check.mjs`. Only use the MCP browser when interaction is strictly required, and close it with `browser_close` when done.

## Browser testing tips (built-in browser)

- For file uploads, populate `input.files` via `canvas -> Blob -> File -> DataTransfer`, then call `form.requestSubmit()`.
- When a script submits a form, read the result in a separate call (navigation interrupts running scripts).
- Images with `loading="lazy"` inside hidden panes do not load; verify visually with `responsive-check.mjs --screens`.
- For 2FA tests, generate TOTP with `(new PragmaRX\Google2FA\Google2FA)->getCurrentOtp(decrypt($user->two_factor_secret))`.

## Mobile (Flutter / Android) device checks

- Start the emulator headless: `emulator -avd <name> -no-window -no-audio -gpu swiftshader_indirect`.
- Install the APK with `adb install -r`.
- Change app language with `adb shell cmd locale set-app-locales <package> --locales <code>` (Android 13+), capture via `adb shell screencap` (or use `scripts/mobile-screens.ps1 -Package <package> -Output <folder>`).
- Combine multiple screenshots into one grid image using `scripts/collage.ps1` (`System.Drawing`) and read it in one call (saves tokens).
- Claude cannot enter screens that require signing into a user account; cover those with widget tests and inform the user.
- Stop the emulator when finished: `adb emu kill`.

## SEO phase

In an SEO phase, extract audits scoring `< 0.9` from Lighthouse (`npx lighthouse <url> --output=json`); if an SEO skill is installed, use it.

## Quality gate

In Laravel projects, Larastan (level 6, no baseline) should be installed. `check.ps1` runs static analysis automatically via `check.json` when `vendor/bin/phpstan` is present.
