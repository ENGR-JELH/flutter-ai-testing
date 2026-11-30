# Security

Behaviour checks a user can do by tapping, plus the device checks. Replace the keys with your app's
(see docs/test-keys.md) and delete cases that don't apply. Use made-up data only.

The agent also runs `security_scan`, `check_storage` and `check_screen_protection`; their findings
go into the same report.

---

## TC-SEC-001: Sign-out ends the session

**Preconditions:** signed in with the test account.

**Steps**
1. Sign out from the app's account page (tap the sign-out button and confirm).
2. Wait for the login page.
3. Press Android Back (`press_back_button`), or on iOS swipe back.
4. Stop and start the app again (`stop_app`, `start_app`).

**Expected**
- After step 2 the login page is shown and signedIn is false.
- After step 3 no signed-in page is shown.
- After step 4 the app opens signed out.

---

## TC-SEC-002: Signed-in pages need a session

**Preconditions:** signed out.

**Steps**
1. Call `<ns>.uiOnlyOpenRoute` with a signed-in route (e.g. `home`), mode `go`.
2. Wait until loading is false.

**Expected**
- The app shows the login page (or the start page), not the signed-in page, and signedIn is false.

> This case uses a shortcut on purpose: it checks the router refuses it.

---

## TC-SEC-003: Login errors don't reveal accounts

**Preconditions:** signed out, on the login page.

**Steps**
1. Sign in with an email that has no account and any password. Note the message.
2. Sign in with the test account email and a wrong password. Note the message.

**Expected**
- Both attempts fail with the same message, so nobody can tell which emails have an account.
- The password field is cleared or stays masked.

> Don't repeat wrong passwords more than the case needs: the server may lock the test account.

---

## TC-SEC-004: Password field is masked

**Preconditions:** signed out, on the login page.

**Steps**
1. Type a made-up password into the password field.
2. Check the field with `get_interactive_elements`.

**Expected**
- The password text is not shown (the field reports it as obscured, or shows dots).

---

## TC-SEC-005: Unexpected input doesn't break the app

**Preconditions:** signed out, on the login page.

**Steps**
1. Enter 500 characters into the email field.
2. Enter `<script>alert(1)</script>` into the email field.
3. Enter `' OR '1'='1` into the email field and anything into the password field, then tap sign in.
4. Enter emoji and right-to-left text into each field.

**Expected**
- The app stays open after every step (no crash, no blank screen).
- Invalid input shows a validation message; nothing signs in.

---

## TC-SEC-006: An expired session sends the user to sign in

**Preconditions:** signed in. The app sets `expireSession` (tool `<ns>.setupExpiredSession`).

**Steps**
1. Call `<ns>.setupExpiredSession`.
2. Do something that calls the server (open another tab, pull to refresh).

**Expected**
- The app tells the user the session ended and shows the login page.
- The app doesn't crash or keep showing the old data.

---

## TC-SEC-007: Storage and screen protection

**Preconditions:** signed in.

**Steps**
1. Call `check_storage`.
2. Open each page with account or personal details by tapping, and call `check_screen_protection` on each.

**Expected**
- `check_storage` finds no high findings (no token in plain storage).
- Pages listed in SECURE_SCREENS are protected.
