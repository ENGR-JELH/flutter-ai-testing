# Writing test cases

Test cases are Markdown files in the app's `test_cases/` folder, one file per area (`login.md`, `account.md`, ...).
`README.md` there is ignored. `list_test_cases` and `get_test_case` read these files, so the format matters.

## Format

```markdown
## TC-LOGIN-001: Sign in with a valid account

**Preconditions:** signed out. A made-up test account from the tester.

**Steps**
1. On `myaccount_login_screen`, enter the email in `login_email_field`.
2. Enter the password in `login_password_field`.
3. Tap `login_sign_in_button`.

**Expected**
- `home_screen` is shown and signedIn is true.
- No error dialog is open.

> If the app-rating dialog opens, tap `app_rating_dialog_okay_button` (Skip).

---
```

- **Heading:** `## TC-<AREA>-<NNN>: <title>`. Ids are unique and never reused. Use the next free number in the file.
- **Preconditions:** the starting state (signed out / signed in / fresh install / a given setting).
- **Steps:** a numbered list. One action per step, naming the control by its **test key** in backticks.
- **Expected:** what a person would check, in page keys (`*_screen`), dialogs, and visible behaviour.
- **Note** (optional): a `>` line after Expected, for known quirks.
- Separate cases with `---`.

## Rules

- Describe what a user sees and does, never the code.
- Use made-up data only. Never put a real person's name, email, phone or address in a case, and never a password:
  write "the test account from the tester".
- Every control a step uses needs a key. If one is missing, add it to the app first (next section), or mark the case
  with `> Not yet automated: <why>`.
- Keep a case short and focused: one behaviour, 2–10 steps.

## Adding test keys to the app

- Page root: `ValueKey('<area>_<page>_screen')` on the page's root widget (usually its `Scaffold`).
- Controls: `ValueKey('<area>_<page>_<element>')`, ending in `_button`, `_field`, `_dropdown`, `_checkbox`, `_tab`...
- Lists: add the index (`ValueKey('home_item_$index')`), never a name or other personal value.
- Never key a widget by its visible text: translations and wording change.
- Then run `dart run flutter_ai_testing:keys check` (must report `problems: 0`) and
  `dart run flutter_ai_testing:keys index` to refresh `docs/test-keys.md`, and add new pages to the page map in
  `docs/AUTOMATION-TESTING.md`.
- Adding keys changes app code: follow the repo's normal review flow and tests.

## Commands for people

```sh
dart run flutter_ai_testing:cases list [area]   # all cases
dart run flutter_ai_testing:cases show TC-LOGIN-001
dart run flutter_ai_testing:cases report        # rebuild test_results/latest.html from the newest run
```
