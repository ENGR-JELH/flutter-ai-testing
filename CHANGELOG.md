# Changelog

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
