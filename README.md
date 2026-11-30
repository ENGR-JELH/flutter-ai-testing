# flutter_ai_testing

Let any AI agent (Claude Code, Codex, Cursor, Copilot, or any MCP client) test your Flutter app
the way a person does, on Android and iOS: start the app on a device, read the screen, tap and
type by test key, confirm which page is open after every step, and report.

One dev dependency, no changes to your app's code: the tools live in a debug-only entrypoint
next to `lib/`. Built on [Marionette](https://pub.dev/packages/marionette_flutter).

**Full guide:** [doc/guide.md](doc/guide.md): setup, keys, configuration, running tests,
writing test cases, tool reference and troubleshooting.

## Set up

```sh
flutter pub add dev:flutter_ai_testing
dart run flutter_ai_testing:init
```

`init` creates only what is missing and never touches `lib/`:

| File | What it is |
|---|---|
| `marionette/main.dart` | Debug-only entrypoint: `runWithAiTesting(app.main)`. |
| `ai-testing.conf` | App id (read from Android), OS permissions to grant, optional test-host check, key settings. |
| `.mcp.json` | Registers the server: `dart run flutter_ai_testing:mcp` (`.fvm/flutter_sdk/bin/dart` in fvm projects). |
| `.claude/skills/flutter-ai-testing/` | The agent skill: how to run test cases, check each step and report. A pointer is added to `AGENTS.md` for other agents. |
| `docs/AUTOMATION-TESTING.md`, `test_cases/README.md` | A testing guide and test-case format to fill in. |
| `.gitignore` | Adds `.marionette/` (connect addresses and run logs) and `test_results/`. |

Then give every page root a key ending in `_screen` (`ValueKey('login_screen')`) and key the
controls tests use. Restart your agent and ask it to "list devices and start the app".

## The MCP server

| Tool | What it does |
|---|---|
| `list_devices` | Android and iOS devices, emulators and simulators. Cached for 30 s (dropped by `start_app` / `stop_app`); `refresh: true` looks again. |
| `batch` | Several UI actions (`tap`, `enter_text`, `scroll_to`, `swipe`, ...) in one call: `steps: [{tool, args}, ...]`. Stops at the first failure; one final `after`. |
| `start_app(device)` | Builds, installs, grants OS permissions, launches `marionette/main.dart` and connects. |
| `attach(device)` | Connects to an app you started with `dart run flutter_ai_testing:run <device>`. |
| `app_status`, `stop_app` | State of each app (starting, running, exited, a known problem). Never returns log text. |
| `where_am_i` | Page stack, `*_screen` keys on screen, open dialogs, loading, signed in, app facts. |
| `check_keys`, `key_index` | Key checks and the key index (`docs/test-keys.md`). |
| `list_test_cases`, `get_test_case` | The app's test cases from `test_cases/*.md`. |
| `save_test_result`, `test_report` | Record pass / fail / blocked per case and step; writes `test_results/<run>.html` and `latest.html`. |
| `full_test_plan` | A full test: new run, static security scan, every case ordered by the state it starts in. |
| `security_scan`, `check_storage`, `check_screen_protection` | Security checks: code and config, what the app stores on the device, screenshot protection. Findings go into the report; secrets and values are never returned. |
| `save_screenshot` | Save the screen for a case; it shows in the report (`test_results/screenshots/<run>/<result>/`, see below). `save_test_result` takes `screenshot: true` too. |
| `list_issues` | The issue files of the current or a given run (case, result, severity, title, path). |
| `tap`, `enter_text`, `scroll_to`, `swipe`, `press_back_button`, `get_interactive_elements`, `take_screenshots`, `hot_restart`, `call_custom_extension`, ... | Marionette's tools, each with an optional `device`, so several devices run side by side. |

### Issue files for failures

### Screenshot folders

Screenshots are saved as `test_results/screenshots/<run>/<result>/<CASE>-<nn>.png`, so failures are easy to find:
`passed` (result `pass`), `failed` (`fail`), `blocked`, `skipped`. A shot taken mid-case waits in `<run>/pending/` and
moves into the folder when `save_test_result` records the result. Running a case again moves its earlier shots to the
latest result's folder (never copies); file names stay the same. The HTML report and issue files link to the final
path, and the report notes the folder per result with counts. Runs from 0.6.0 (flat files) still render, and are
migrated into folders the next time a result is saved in them.

When `save_test_result` records `fail` or `blocked`, the server writes a Markdown issue to
`test_results/issues/<run>/<CASE-ID>.md`, ready to paste into Jira or GitHub, next to a failure screenshot:

- Sections: title (`[CASE-ID] case title: short actual result`), severity, environment (app id, version from
  `pubspec.yaml`, device name, platform and OS, entrypoint, run, time), test case link, preconditions, numbered steps to
  reproduce with the failed step marked, expected, actual, the last `where_am_i`, notes and the screenshots
  (`![label](../../screenshots/<run>/failed/<file>.png)`, so they render from the file's own folder), and a link to the HTML report.
- The agent fills `actual`, `failed_step`, `severity` (critical, major, minor, trivial) and `issue_title` on
  `save_test_result`; `expected_override` is for the rare case where the case's Expected text does not fit. Severity
  defaults to the case's `**Priority:**` line (critical, high = major, medium = minor, low = trivial), else `unset`.
- With no screenshot saved for the case, one is taken ("Failure screen"), unless `SCREENSHOTS=off` or the page is in
  `SCREENSHOT_BLOCK_SCREENS`: the file then says why and the save still succeeds.
- Running the case again replaces the file. A later `pass` (or any result not in `ISSUE_ON`) in the same run
  **removes** it, so the folder lists only what still fails. Its screenshots stay and move to the new result's folder.
- The HTML report links each failed row to its file and shows the issue count with a link to the folder.
  `list_issues` returns the files.
- Privacy: each file starts with "Made-up test data only. Check screenshots for personal data before sharing."
  Emails, tokens, `password: value` pairs, phone-like numbers and UUIDs are masked, `ISSUE_REDACT` adds your own
  text (the test account), and the device id is left out when the device name is known. Typed `enter_text` values are
  never recorded by the server.

Settings in `ai-testing.conf`:

| Key | Meaning |
|---|---|
| `ISSUE_REPORTS=on\|off` | Default `on`. `off` writes no issue files, takes no automatic screenshot and leaves existing files alone. |
| `ISSUE_ON=fail,blocked` | Results that get a file (default `fail,blocked`; `skipped` is allowed too). |
| `ISSUE_TEMPLATE=<path>` | Your own Markdown layout (path from the app folder), e.g. a Jira bug template. |
| `ISSUE_REDACT=a,b` | Extra text to mask in issue files. |

Template placeholders (`{{name}}`; unknown names stay as written; the privacy line is added at the top if the
template lacks it): `privacy`, `title`, `case_id`, `case_title`, `case_file`, `case_link`, `severity`, `result`,
`run_id`, `date_time`, `app_id`, `app_version`, `device`, `target`, `environment`, `preconditions`, `steps`,
`failed_step`, `expected`, `actual`, `where_am_i`, `notes`, `screenshots`, `report_link`.

Status and read-only calls (`app_status`, `list_devices`, `list_test_cases`, `get_test_case`, `check_keys`) run at once, even while an action is running; UI actions and anything that touches an app session run one after another.

Every action's reply ends with `after: {...}`: where the action led once the screen settled and
loading finished (up to 15 s, `AI_TESTING_LOADING_WAIT`). A call that gets no answer in 45 s
(`AI_TESTING_CALL_TIMEOUT`) fails with a hint instead of hanging. The server sends its rules
as MCP `instructions` (normal path first, no personal data, check every step).

### Other clients

`init` writes `.mcp.json`, which Claude Code and Cursor (`.cursor/mcp.json`, same shape) read.

| Client | How |
|---|---|
| Codex | `~/.codex/config.toml`: `[mcp_servers.flutter-ai-testing]` `command = "dart"` `args = ["run", "flutter_ai_testing:mcp"]` (run from the app folder) |
| VS Code / Copilot | `.vscode/mcp.json`: `{"servers": {"flutter-ai-testing": {"command": "dart", "args": ["run", "flutter_ai_testing:mcp"]}}}` |

## Configure

Without a config the tools already report the `*_screen` keys on screen, dialogs and loading.
Add a config for page names, sign-in state and shortcuts:

```dart
import 'package:flutter_ai_testing/flutter_ai_testing.dart';
import 'package:my_app/main.dart' as app;

void main() => runWithAiTesting(
      app.main,
      config: AiTestingConfig(
        namespace: 'myapp',
        routeStack: () => GoRouterTools.stack(app.router),     // go_router; any router works
        location: () => GoRouterTools.location(app.router),
        isSignedIn: () => app.session.isSignedIn,
        appState: () => {'tab': app.currentTab},                // non-personal facts only
        signOut: () => app.session.signOut(),                   // enables setupSignedOut
        uiOnlyRoutes: const ['login', 'settings'],
        openRoute: (name, {required replace}) =>
            GoRouterTools.open(app.router, name, replace: replace),
      ),
      // Teach Marionette custom buttons and fields it doesn't recognise:
      marionette: MarionetteConfiguration(
        isInteractiveElement: (e) => e.widget is AppButton,
      ),
    );
```

| Setting | For |
|---|---|
| `namespace` | Tool prefix: `myapp.whereAmI`, `myapp.setupSignedOut`, `myapp.uiOnlyOpenRoute`, `myapp.uiOnlyOpenScreen`. |
| `routeStack`, `location` | Page names in `where_am_i`. |
| `isSignedIn`, `signOut` | Signed-in state, and the `setupSignedOut` test-setup tool. |
| `appState` | Extra facts, such as the selected tab. |
| `uiOnlyRoutes` + `openRoute`, `uiOnlyScreens` | UI-only shortcuts to open a page directly. |
| `loadingWidgetTypes` | Widget types that mean "still loading" (default: the stock spinners). |

`ai-testing.conf` settings: `APP_ID`, `TARGET`, `ANDROID_PERMISSIONS`, `IOS_PERMISSIONS`,
`FLUTTER_VERSION`, `DEFINE_NAME` / `DEFINE_DEFAULT` / `DEFINE_MUST_CONTAIN` (a `--dart-define`
with a safety check, so tests can't run against a production host), and the `KEYS_*` settings
for the key index. The template written by `init` explains each one.

## Commands

```sh
dart run flutter_ai_testing:init                  # set up an app
dart run flutter_ai_testing:mcp                   # the MCP server (your agent starts it)
dart run flutter_ai_testing:run <device-id>       # start the app yourself; then `attach`
dart run flutter_ai_testing:keys check            # fail on keys that look like contact data
dart run flutter_ai_testing:keys index            # write docs/test-keys.md
dart run flutter_ai_testing:cases list|show <id>|report   # test cases and the HTML report
dart run flutter_ai_testing:security scan          # static security scan (exit 1 on high findings; for CI)
dart run flutter_ai_testing:init --update-skill   # refresh the agent skill after upgrading
```

## Agent skill

`skills/flutter-ai-testing/` is a skill any agent can follow: get ready, start the app, pick
cases, run each step and check `after:`, record results, report. `init` copies it to
`.claude/skills/flutter-ai-testing/` (Claude Code loads it on its own) and adds a pointer to
`AGENTS.md` (Codex, Copilot, Cursor and others read that). Ask "run TC-LOGIN-001 on the
emulator", "test this change in the app", "run a full test" or "run the security checks".

## Rules the tools are built around

- **The normal path first.** A test reaches every page by tapping, like a user. `uiOnly…`
  shortcuts are for checking one page's layout only, and a report must say when one was used.
- **No personal data.** Tools return route names, keys, booleans and codes. App logs go to
  `.marionette/<device>.log` and are never returned; Marionette's `get_logs` is not exposed.
  Use made-up test accounts, passed in the conversation, never written to a file.
- **Debug and profile builds only.** `runWithAiTesting` throws in release mode, and nothing in
  `lib/` imports it, so release builds don't contain it.

## Limits

- Only the Flutter UI: OS permission dialogs and the keyboard are native. Permissions listed in
  `ai-testing.conf` are granted for you (Android after install, iOS simulator before launch).
  For other native UI use a tool such as [Maestro](https://maestro.mobile.dev).
- The app must be in the foreground: in the background it draws no frames.
- On Android, Back on the first page closes the app.

## Develop

```sh
flutter pub get && flutter analyze && flutter test
cd example && flutter pub get && flutter analyze marionette lib
```

`example/` depends on the package by path. To test the server for real, open `example/` in an
MCP client with an emulator running and drive it (`start_app`, taps, `where_am_i`, `stop_app`).
