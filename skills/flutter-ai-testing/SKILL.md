---
name: flutter-ai-testing
description: Test a Flutter app on an Android emulator or iOS simulator the way a person does, using the flutter-ai-testing MCP server. Use it to run test cases from test_cases/*.md, check that a change works in the real app, explore pages, reproduce a bug by tapping, or write new test cases, and to produce the HTML test report. Triggers on "run TC-...", "test this on the emulator/simulator", "AI app test", "check it in the app", "explore the app", "write a test case".
---

# Flutter AI testing

You drive a running Flutter app through the **flutter-ai-testing** MCP server: start it on a device, tap and type by
test key, confirm which page is open after every step, record pass or fail per test case, and hand the user an HTML
report. The app needs the `flutter_ai_testing` dev dependency and its `marionette/main.dart` entrypoint
(set up with `dart run flutter_ai_testing:init`).

Read the app's own guide first when it exists: `docs/AUTOMATION-TESTING.md` (page map: each page's `*_screen` key and
the normal path to it) and `docs/test-keys.md` (every key, page by page).

## Golden rules

1. **Reach pages the normal way, by tapping**, from where the case starts. The app's `<ns>.uiOnlyOpenRoute` /
   `<ns>.uiOnlyOpenScreen` tools skip the user path: use them only when the user asks for a layout check of one page,
   and say so in the report. A shortcut never counts as passing a flow.
2. **Check every step.** Each action's reply ends with `after: {...}`. Confirm the expected `*_screen` key is in
   `visibleScreens`, the expected dialogs are open, and `loading` is false before the next step. Never assume a tap
   worked.
3. **No personal data.** Type only the made-up test account the user gives you for this run, and never write it to a
   file, test case, commit, PR, report or memory. Don't quote names, emails, phone numbers or addresses that appear on
   screen. Avoid `get_interactive_elements` and screenshots on pages that list people (it returns their names); use
   keys, `where_am_i` and index-based keys instead. Pages in `SCREENSHOT_BLOCK_SCREENS` (`ai-testing.conf`) refuse
   screenshots; `SCREENSHOTS=off` turns them off for the app.
4. **Stay on test servers.** Never change the app's test-host check (`DEFINE_MUST_CONTAIN` in `ai-testing.conf`).
5. **Report honestly.** A step the tools couldn't do is `blocked`, not `pass`. Say what you skipped and why.

## Workflow

### 1. Get ready
- Confirm the tools exist (`list_devices`, `start_app`, `where_am_i`, `list_test_cases`, ...). If not, ask the user to
  approve or restart the `flutter-ai-testing` MCP server in the app folder. Don't install anything.
- `list_devices`. Prefer an Android emulator; add the iOS simulator when the change is iOS-specific or asked for.
  Never use a physical device unless the user names it. Don't close or reuse an app the user has open.
- Ask for a made-up test account if the cases need sign-in.

### 2. Start the app
- `start_app(device)` (from a git worktree, also pass `app_dir`). The first build takes minutes. If it returns
  `starting`, call `app_status` until `running`. If `problem` is set, report it (it is a fixed message; logs are never
  shown) and suggest the user runs `dart run flutter_ai_testing:run <device>` to see the build error.
- Set the starting state the case asks for:
  - signed out: `call_custom_extension("<ns>.setupSignedOut")` (find `<ns>` with `list_custom_extensions`);
  - signed in: sign in through the login page as a test step;
  - fresh install: `stop_app`, then the user (or `adb shell pm clear <app id>`) clears the app's data, then `start_app`.

### 3. Pick the cases
- `list_test_cases` (optionally `area`), then `get_test_case(id)` for each one you will run. It returns
  preconditions, the numbered `stepList` and expected results.
- Asked to "test this change"? Map each acceptance criterion or bug-reproduction step to a case. If none exists,
  write one first (see [references/test-cases.md](references/test-cases.md)) and tell the user you added it.

### 4. Run each case
For each step in `stepList`:
1. Do it with the matching tool, targeting by **key** (best), then Semantics identifier, then visible text:
   `tap`, `enter_text`, `scroll_to` (before tapping something off screen), `swipe`, `long_press`, `press_key`.
2. Read `after:`. If `loading` is true, call `where_am_i` until it is false. If the page didn't change yet but the
   step navigates (some screens load data before they open), call `where_am_i` once more before judging.
3. Compare with the case: right page (`visibleScreens`), right dialog, right signed-in state.
4. On a mismatch, stop the case: mark that step `fail` (the app did the wrong thing) or `blocked` (you couldn't do
   the step), note what you saw, and go on to the next case from a clean starting state.

Navigation tips:
- Go back with the page's own back button key. Android Back (`press_back_button`) on the first page closes the app.
- A dialog blocks the controls behind it: close it (its button key) before tapping the page.
- Tabs and lists usually have index keys: `nav_tab_<name>`, `<list>_item_0`. Prefer those to reading the screen.
- Unknown key? Check `docs/test-keys.md`. Only as a last resort, `get_interactive_elements` on a page without
  personal data.

### 5. Record the result
After each case, `save_test_result`:
```json
{"id": "TC-LOGIN-001", "result": "pass",
 "steps": [{"result": "pass"}, {"result": "pass"}, {"result": "pass", "note": "home_screen shown"}],
 "notes": "Rating dialog appeared after sign-in and was skipped"}
```
- `result`: `pass`, `fail`, `blocked` (couldn't finish: missing key, native dialog, timeout) or `skipped`.
- One `steps` entry per step, in order. Notes say what happened in page keys and plain words.
- **Screenshots for the report** when the case is a UI or layout check, a step fails, or the case or user asks:
  - during the case, `save_screenshot(id, label)` saves the screen now (label it, e.g. "Step 3: error dialog");
  - at the end, `save_test_result(..., screenshot: true, screenshot_label: "...")` saves the final screen.

  They show as thumbnails in that case's row (`test_results/screenshots/<run>/`). The image isn't returned to you
  unless you pass `show: true`: use that only when you must judge the layout yourself.
- Re-running a case replaces its row. `start_new_run: true` starts a separate report.

### 6. Finish
- `test_report` returns the report path (`test_results/<run>.html` and `test_results/latest.html`) and totals.
- `stop_app` when you are done, unless the user wants to keep looking.
- Keep the `screenshots/` folder next to the report when you share it: the HTML links the images.
- If the run changed `ios/Podfile.lock` or `linux/flutter/generated_plugins.cmake`, tell the user: those are not part
  of the change.
- Reply with a short table (case, result, one-line note), the report path, and any follow-ups (app bugs found,
  missing keys, flaky steps). Failures need a person to confirm.

## Tools

| Tool | Use |
|---|---|
| `list_devices` | Devices that can run the app |
| `start_app(device, app_dir?, wait_seconds?)` | Build, install, grant permissions, launch, connect |
| `attach(device)` | Connect to an app the user started with `dart run flutter_ai_testing:run <device>` |
| `app_status` / `stop_app` | State and known problem / stop |
| `where_am_i` | Page stack, `*_screen` keys on screen, dialogs, loading, signed in, app facts |
| `list_test_cases(area?)` / `get_test_case(id)` | The app's cases from `test_cases/*.md` |
| `save_test_result(id, result, steps, notes, screenshot?)` | Record a case and update the HTML report |
| `save_screenshot(id, label?, show?)` | Save the screen now for a case's report row |
| `test_report(run?)` | Report path and totals |
| `tap`, `enter_text`, `scroll_to`, `swipe`, `long_press`, `double_tap`, `press_key`, `press_back_button` | Act on the app; each reply ends with `after: {...}` |
| `get_interactive_elements` | What is on screen (includes visible text: avoid on pages with personal data) |
| `take_screenshots` | Look at the screen yourself (not saved to the report; use `save_screenshot` for that) |
| `hot_reload` / `hot_restart` | After a code change during a session |
| `list_custom_extensions` / `call_custom_extension` | The app's own tools: `<ns>.whereAmI`, `<ns>.setupSignedOut`, `<ns>.uiOnly…` |
| `check_keys` / `key_index` | Validate keys / regenerate `docs/test-keys.md` |

Every tool takes an optional `device` when several apps run at once.

## More

- Writing and fixing test cases, adding keys: [references/test-cases.md](references/test-cases.md)
- Errors and what to do: [references/troubleshooting.md](references/troubleshooting.md)
