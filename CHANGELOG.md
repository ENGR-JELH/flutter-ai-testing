# Changelog

## Unreleased

- Screenshots are sorted by result: `test_results/screenshots/<run>/<result>/<CASE>-<nn>.png`, where the folder is
  `passed` (result `pass`), `failed` (`fail`), `blocked` or `skipped`.
  - A shot taken before the result is known (`save_screenshot` mid-case) waits in `<run>/pending/` and moves into the
    result folder when `save_test_result` records the result. File names do not change and stay unique across the
    run's folders.
  - Running a case again: the latest result wins. The case's earlier shots move to the new result's folder (moved,
    never copied) and their links in the run JSON are rewritten.
  - The HTML report, issue files (`../../screenshots/<run>/failed/...`), `test_results/runs/<run>.json` and the
    `save_test_result` summary line ("screenshots: 1 passed, 2 failed") all use the new paths. The issue file is
    written after the move, so it links to the final place. The report shows a note with the folder per result and the
    count in each.
  - Runs made by 0.6.0 (flat `<run>/<file>.png`) still render as they are. Continuing such a run migrates its flat
    shots into the folders on the next `save_test_result` and rewrites their paths in the run JSON. Moves stay inside
    the run's screenshots folder; a missing file or an unexpected path is left alone.

## 0.6.0

- Issue files: when `save_test_result` records `fail` or `blocked`, the server writes
  `test_results/issues/<run>/<CASE-ID>.md`: title, severity, environment, steps to reproduce (failed step marked),
  expected and actual result, the last `where_am_i`, notes and the screenshots, ready to paste into Jira or GitHub.
  - With no screenshot saved for the case yet, one is taken ("Failure screen") unless `SCREENSHOTS=off` or the page
    is in `SCREENSHOT_BLOCK_SCREENS`; the file then says why.
  - Running the case again replaces the file; a `pass` (or any result not in `ISSUE_ON`) in the same run removes it.
  - `save_test_result` takes optional `actual`, `expected_override`, `severity`, `failed_step` and `issue_title`.
    New read-only `list_issues` tool (kept in the ordered queue: it reads files `save_test_result` writes).
  - The HTML report links each failed row to its issue file and shows the issue count with a link to the folder.
  - Settings: `ISSUE_REPORTS=on|off`, `ISSUE_ON`, `ISSUE_TEMPLATE` (`{{placeholders}}`), `ISSUE_REDACT`.
  - Privacy: every file starts with "Made-up test data only..." and emails, tokens, `password: value` pairs, phone-like
    numbers, UUIDs and `ISSUE_REDACT` text are masked. The device id is not written when the device name is known.
  - Test cases may add a `**Priority:**` line (critical, high, medium, low) for the default severity.
  - `list_devices` rows now include `sdk` (for example "Android 14 (API 34)") when Flutter reports it.
- Faster server: read-only and status tools (`app_status`, `list_devices`, `list_test_cases`, `get_test_case`,
  `check_keys`, plus `initialize`, `ping`, `tools/list`) no longer wait behind a running call. UI actions and
  anything that touches an app session still run one at a time, in order. Replies are always whole lines.
- `list_devices` passes `--device-timeout 2` to `flutter devices` (`AI_TESTING_DEVICE_TIMEOUT` seconds to
  change it), caches the answer for 30 s, and drops it on `start_app` / `stop_app`. New optional `refresh: true`.
- New `batch` tool: an ordered list of UI actions in one call, stopping at the first failure, with a result per
  step and one final `after`. Skill and server instructions tell agents to use it for simple sequences.
- A connect attempt shared by concurrent callers no longer risks starting two marionette_mcp processes.

## 0.5.0

- Full test: `full_test_plan` starts a new run, runs the static security scan and returns every case in
  phases by starting state (signed out, signed in, changes data, walkthroughs), plus the device checks.
- Security checks, with a "Security checks" section in the report:
  - `security_scan` and `dart run flutter_ai_testing:security scan` (CI): hard-coded secrets, http URLs,
    logged tokens, Android manifest and network config, iOS ATS. Never opens env, Firebase or signing files.
  - `check_storage`: plain-text tokens in SharedPreferences / NSUserDefaults, local databases. Key names only.
  - `check_screen_protection`: FLAG_SECURE on the page on screen; `SECURE_SCREENS` lists pages that must have it.
  - Settings: `SECURITY_SCAN_DIRS`, `SECURITY_IGNORE`, `SECURE_SCREENS`, `IOS_BUNDLE_ID`.
- `AiTestingConfig.expireSession` enables `<ns>.setupExpiredSession` for expired-session cases.
- `init` creates `test_cases/security.md` with starter security cases.
- A restarted server keeps adding to the newest run when it is less than 12 hours old.
- Skill: full-test and security sections, `references/security.md`.

## 0.4.0

- Screenshots in the report: new tool `save_screenshot(id, label)` and `screenshot: true` on
  `save_test_result`. Images are saved to `test_results/screenshots/<run>/` and shown as thumbnails in
  the case's row; they are returned to the agent only with `show: true`.
- `ai-testing.conf`: `SCREENSHOTS=off` turns them off; `SCREENSHOT_BLOCK_SCREENS` lists page keys that
  must never be captured.
- The MCP server now exits when the client closes it, even after `attach` (marionette_mcp is killed if
  it ignores SIGTERM).

## 0.3.0

- Test cases: new tools `list_test_cases`, `get_test_case`, `save_test_result` and `test_report`
  read `test_cases/*.md` and record pass / fail / blocked / skipped per case and step.
- HTML report: each save writes `test_results/<run>.html` and `test_results/latest.html`
  (self-contained, light and dark), plus the raw JSON. New command `cases list|show|report`.
- Agent skill `skills/flutter-ai-testing/`: the full testing routine for any agent. `init` copies
  it to `.claude/skills/` and points `AGENTS.md` at it; `init --update-skill` refreshes it.
- `init` registers `.fvm/flutter_sdk/bin/dart` in fvm projects (fvm's blank stdout line broke MCP
  clients) and ignores `test_results/`.

## 0.2.0

- Now a package: add it as a dev dependency and run `dart run flutter_ai_testing:init`.
  Nothing is copied into the app any more.
- The MCP server is Dart (`dart run flutter_ai_testing:mcp`): no Python needed. It runs
  `marionette_mcp` from the app's own dependencies, so no global install and no version mismatch.
- `runWithAiTesting(app.main, config: ...)` replaces the hand-written entrypoint.
- `GoRouterTools` reads the go_router page stack without the package depending on go_router.
- New commands: `run` (start the app yourself, then `attach`) and `keys check|index`.
- Removed `install.sh` and the Python and shell scripts.

## 0.1.0

- First version: in-app tools, Python MCP server, launch script and key scripts, installed into
  apps as copies.
