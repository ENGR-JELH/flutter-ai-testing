# Issue files for failures

When you save `fail` or `blocked`, the server writes `test_results/issues/<run>/<CASE-ID>.md`: Markdown a person can
paste into Jira or GitHub, with the failure screenshot next to it. You supply the facts; the server adds the rest.

## What you give `save_test_result`

| Field | For | Notes |
|---|---|---|
| `actual` | fail, blocked | What happened instead of Expected, plain words and page keys. Falls back to the failed step's note, then `notes`. |
| `failed_step` | fail, blocked | Step number, 1-based. Falls back to the first step you reported as `fail` (then `blocked`). |
| `severity` | fail, blocked | `critical` (data loss, crash, blocks sign-in), `major` (a feature does not work), `minor` (works with a defect), `trivial` (cosmetic). Falls back to the case's `**Priority:**`, then `unset`. |
| `issue_title` | fail, blocked | Short, specific: "No error dialog after a wrong password". The server prefixes `[CASE-ID]`. Default: case title plus a short actual result. |
| `expected_override` | rare | Only when the case's Expected text does not describe what should have happened here. |

The server adds: environment (app id, version from `pubspec.yaml`, device name/platform/OS, entrypoint, run, time),
the case link, preconditions, numbered steps with the failed one marked, the last `where_am_i`, notes, screenshots and
a link to the HTML report.

## Screenshots

If the case has no screenshot saved yet, the server takes a "Failure screen". When `SCREENSHOTS=off` or a page in
`SCREENSHOT_BLOCK_SCREENS` is on screen it takes none and the file says why; the save still works. To show a different
moment, call `save_screenshot(id, label)` before `save_test_result`.

## Re-runs and passes

Running the case again replaces its issue file. A later `pass` (or `skipped`) for the case in the same run removes the
file, so `list_issues` shows only what still fails. A new run starts with an empty issues folder.

## Privacy

- Every file starts with "Made-up test data only. Check screenshots for personal data before sharing."
- The server masks emails, tokens, `password: value` pairs, phone-like numbers and UUIDs, and anything in
  `ISSUE_REDACT`. That is a safety net: write facts without values ("typed the test password", not the password).
- Look at the screenshot before sharing: the server cannot see personal data in an image.

## Settings and template (`ai-testing.conf`)

`ISSUE_REPORTS=on|off`, `ISSUE_ON=fail,blocked`, `ISSUE_TEMPLATE=<path>` (a Markdown file with `{{placeholders}}`, listed
in the README), `ISSUE_REDACT=<text>,...`. Tell the user if issue files are off and they expected them.
