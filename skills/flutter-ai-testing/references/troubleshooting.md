# Troubleshooting

| Symptom | What to do |
|---|---|
| The flutter-ai-testing tools are missing | Ask the user to approve the server in their agent, or restart the agent in the app folder. In fvm projects `.mcp.json` must call `.fvm/flutter_sdk/bin/dart`, not `fvm dart` (fvm prints a blank line the client can't read). On Windows it may need `cmd /c dart run flutter_ai_testing:mcp`. |
| `start_app`: "no ai-testing.conf" | The app isn't set up: the user runs `dart run flutter_ai_testing:init`. |
| `start_app` returns `starting` | Normal for the first build. Call `app_status` every 30–60 s until `running`. |
| `problem: Android build failed` / `iOS build failed` | Stop. Ask the user to run `dart run flutter_ai_testing:run <device>` to see the error. Never read `.marionette/*.log`: it can contain personal data. |
| `problem: lost connection to the device` | The app closed or crashed. If it happened right after one of your actions, that is a finding: record the step and what you did. Then `start_app` again. |
| "refusing: X must contain ..." | The test build would point at a non-test host. Don't work around it; tell the user. |
| "no answer from the app within 45s" | The app is in the background, behind another app, or stopped at a breakpoint. Ask the user to bring it to the front, then retry once. |
| "Element matching {key: ...} not found" | In order: is the page right (`where_am_i`)? Is a dialog covering it (`dialogs`)? Is it off screen (`scroll_to` first)? Is the key right (`docs/test-keys.md`)? Is it built at run time (`..._$index`)? |
| A tap reports the old page | The next page may still be loading data. Call `where_am_i` again before you judge. |
| A custom button can't be tapped or isn't listed | The app hasn't taught Marionette that widget: it needs `isInteractiveElement` in its `MarionetteConfiguration`. Mark the step `blocked` and note it. |
| An OS permission dialog or the keyboard blocks the app | Native UI is invisible to these tools. Permissions in `ai-testing.conf` are granted up front; anything else is `blocked`, with manual steps for a person. |
| The app closed after Back on Android | Back on the first page closes the app. `start_app` again and use the page's own back buttons. |
| `setupSignedOut` crashes the app on start | Some apps can't navigate while their splash screen is starting. Wait until `where_am_i` shows a page other than splash. |
| `visibleScreens` is empty | That page has no `*_screen` key. Judge by `stack` and what the case expects, and suggest adding the key. |
