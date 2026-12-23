---
name: verify-web
description: >-
  Verify a web app change by driving the real browser UI end-to-end and observing what a
  user would see — not by calling the API directly, and not by running the test suite. Use
  when verifying, checking, or confirming that a web / frontend / full-stack change works
  from the user's perspective: login, forms, uploads, navigation, list/detail views,
  rendering. Trigger after editing UI components, pages, routes, or handlers that a browser
  reaches, even when the user doesn't say "verify". Web apps with a browser UI only — not
  CLI tools, libraries, or API-only backends with no UI (those have no UI surface to drive).
---

# Verify a web app from the UI

Verify changes by driving the running app in a real browser (`playwright-cli`) and
observing what a user actually sees.

## Non-negotiable rules

1. **Drive the browser, not the API.** If a user reaches a behavior through the UI, test
   it through the UI — never substitute `curl`/`fetch` calls. (You may use fast setup like
   seeded users or deep links to *reach* a screen, as long as the changed interaction
   itself runs through the UI.)
2. **Don't substitute the test suite.** Running unit/E2E tests proves CI passes, not that
   the live UI works as intended. Reading tests to learn expected flows is fine; still
   drive the real browser.

## Approach

Scale the depth of verification to the change — don't turn a copy tweak into a heavy
ceremony, and don't skip edge cases on complex flows.

1. **Ground yourself in the diff.** Read the actual changed hunks (not just file lists or
   PR claims) to see which screens, routes, and interactions are affected. If nothing is
   browser-reachable, report **SKIP** (no UI surface) and stop.
2. **Bring the app up.** Use an existing project launch skill if available; otherwise
   check `README`, `package.json`, `docker-compose.yml`, `Makefile`, etc. Confirm the app
   actually loads in the browser before testing. Only ask the user if you genuinely can't
   determine how to start the app or obtain test credentials.
3. **Drive and observe in one browser session.** Use headless `playwright-cli` and avoid
   clearing console/network buffers mid-flow so load-time errors aren't lost. Check the
   signals relevant to the change:
   - **Persistence**: after any mutating action, reload or re-navigate to confirm the
     change actually persisted (catch silent failures behind green toasts).
   - **Console & network**: inspect `playwright-cli console` and `requests` for warnings,
     JS errors, and failed requests.
   - **UX & error states**: check loading/feedback states, error message clarity, and
     whether behavior matches what the diff/PR claims.
   - **Visuals**: take screenshots when layout, styling, or visual state matters (include a
     narrow viewport if responsive layout is touched). Never fake a verdict on animation
     or motion smoothness from static frames — flag that for human review.
   - **Edge probe**: for non-trivial changes, probe at least one realistic off-happy-path
     case (empty/invalid input, double submit, stale state, adjacent path).

## Reporting

Report concisely inline:
- **Verdict**: `PASS`, `FAIL`, `BLOCKED`, or `SKIP` (when in doubt, don't give a false
  `PASS`).
- **Context**: how the app was run (command/URL) and what was tested.
- **Evidence & findings**: key UI actions taken, observed outcomes (including console/
  network issues, screenshots taken, or claim-vs-behavior mismatches), and anything worth
  fixing or turning into a regression test.
