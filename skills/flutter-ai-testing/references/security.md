# Security checks

Three tools plus behaviour cases. None of them returns a secret or a stored value: findings name the rule, the file
and line or the key name, and what to do. Every finding goes into the report's "Security checks" section.

## The tools

| Tool | Needs | Checks |
|---|---|---|
| `security_scan` | nothing (no device) | Dart code in `SECURITY_SCAN_DIRS` (default `lib`): hard-coded keys and tokens (AWS, GitHub, Slack, Stripe, JWT, Google, private keys, `password = '...'`), plain `http://` URLs, log calls that mention tokens or passwords. Android manifest: `debuggable`, cleartext traffic, `allowBackup`, exported components without a permission, deep links. Network security config. iOS `Info.plist`: ATS turned off or relaxed. |
| `check_storage` | the debug build installed (Android emulator / device, or iOS simulator) | SharedPreferences / NSUserDefaults values that are JWTs or token-like under a sensitive name (high), sensitive-looking key names (medium), id- or hash-like values (info), flutter_secure_storage files (info: expected), local databases (info). Run it **while signed in**, when tokens exist. |
| `check_screen_protection` | the app on screen (Android) | Whether the page has FLAG_SECURE (blocks screenshots, recording and the recent-apps preview). Pages listed in `SECURE_SCREENS` must be protected (medium when not). On iOS it returns what to check by hand. |

It never opens `.env*`, `google-services.json`, `GoogleService-Info.plist`, `key.properties`, keystores or
provisioning profiles.

People and CI can run the scan too: `dart run flutter_ai_testing:security scan [--fail-on high|medium|low]` (exits 1
when a finding at that level or higher is left).

## Severities

| Severity | Meaning | What to do |
|---|---|---|
| high | Exploitable as is: a real secret in the app, plain-text token, cleartext for every host, ATS off, debuggable release | Report it as a bug; fix before release. |
| medium | Weakens security: backups on without rules, exported component, sensitive page without protection, hard-coded value | Fix, or accept it in `SECURITY_IGNORE` with a reason in the PR. |
| low | Worth a look: a log line that mentions a token, backups on with rules | Check the code. |
| info | For the record: Firebase client keys, deep links, encrypted storage, protected pages | Nothing, unless it surprises you. |

Accepted risks go in `ai-testing.conf`: `SECURITY_IGNORE=rule` or `rule:path`, comma-separated.

## Behaviour cases (`test_cases/security.md`)

`init` creates a starter file. Typical cases:

- **Sign-out ends the session:** after sign-out, Back and an app restart don't return to signed-in pages.
- **Signed-in pages need a session:** while signed out, `uiOnlyOpenRoute` to a signed-in route must end on login.
  (This is the one place a shortcut is the test: it checks the router's guard.)
- **Login errors don't reveal accounts:** wrong password and unknown email give the same message.
- **Password masked:** dots by default; the show/hide toggle works.
- **Unexpected input:** very long text, `<script>`, `' OR '1'='1`, emoji and RTL text don't crash or sign in.
- **Expired session:** `<ns>.setupExpiredSession` (the app's `expireSession` hook) then a server call: the app asks
  the user to sign in again.
- **Storage and screen protection:** `check_storage` and `check_screen_protection` on pages with personal details.

Run wrong-password cases once per run: the server may lock the test account. The expired-session case signs the
device out, so put it last in the signed-in phase or sign in again after it.

## Not covered

API and backend tests (auth bypass, IDOR, rate limits), traffic interception and certificate pinning, reverse
engineering, root and jailbreak detection, and a full OWASP MASVS audit. Use MobSF and a proper penetration test for
those.
