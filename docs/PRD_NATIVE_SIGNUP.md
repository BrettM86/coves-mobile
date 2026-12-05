# PRD: Native sign-up screens (mobile)

Requested by Bretton 2026-12-04. Replaces PRD_SIGNUP decision D5's mobile path ("Create account" opens the web `/signup` page in the in-app browser session) with native Flutter screens. The native first-sign-in flow and verify-email banner stay as they are.

Branch `prd/prd_native_signup`, based on `demo/signup-all` (sign-in prompts + create account via browser + first-sign-in flow).

## Source of truth

- Web flow: `coves-frontend` branch `tdd/signup-form` (`255df5a8`): `src/routes/signup/+page.svelte`, `src/lib/feature/signup/flow.svelte.ts`, copy in `src/lib/app/state/i18n/en.json` under `signup`.
- Backend: the demo AppView on home-pc `:8092` runs `coves` `66695014` (descendant of `prd/prd_signup`). Contract read from its handlers, not only `docs/PRD_SIGNUP.md` ("Revision 2026-11-30").

## Endpoints (verified against the handler code)

All unauthenticated, JSON, on `EnvironmentConfig.apiUrl`.

| Call | Input | 200 | Errors the client branches on |
|---|---|---|---|
| `GET /xrpc/social.coves.actor.checkHandleAvailability?handle=<full handle>` | — | `{available: true}` / `{available: false, reason: "taken"}` / `{available: false, reason: "invalid", message}` | 400 `InvalidRequest`, 502 `UpstreamFailure`, 429 plain text. Advisory only. |
| `POST /xrpc/social.coves.actor.requestSignupEmailCode` | `{email, turnstileToken}` | `{signupTicket, verification: "codeSent" \| "skipped"}` | 400 `InvalidEmail`; 403 `InvalidCaptcha`; 429 (route limit plain text, per-address cap JSON `RateLimitExceeded`); 503 `CaptchaUnavailable`, `SignupDisabled` |
| `POST /xrpc/social.coves.actor.createAccount` | `{handle, email, password, acceptedTermsVersion, signupTicket, emailCode?}` (unknown fields rejected; `emailCode` omitted for `skipped`) | `{did, handle}` | 400 `InvalidEmailCode`, `ExpiredSignupTicket`, `InvalidSignupTicket`, `EmailAlreadyRegistered`, `InvalidHandle` (message says why), `HandleNotAvailable`, `InvalidEmail`, `WeakPassword` (message), `InvalidTermsVersion`, `AccountNotCreated`, `InvalidRequest`; 429; 500 `AccountSetupIncomplete`; 503 `SignupDisabled`, `PDSUnavailable` |

Terms version: `users.CurrentTermsVersion = "2026-11-14"`.

Handle suffix: the backend requires `.<instance domain>`, which is `coves.social` unless the AppView is configured otherwise (the default `did:web:coves.social`). The local stack and the `:8092` demo both use `.coves.social`, so `EnvironmentConfig.handleSuffix` is `.coves.social` in every environment. (Web's dev fallback `.local.coves.dev` is refused by this backend; the demo sets `PUBLIC_HANDLE_SUFFIX=.coves.social`.)

## Screens

One route, `/signup` (`SignupScreen`), three cards that slide horizontally, "Step N of 3" under the title, and "Already have an account? Log in" at the bottom. Copy is the web's, word for word.

1. **Account.** Username field (no autocorrect, no capitalisation), "Your handle: `<username>.coves.social`", availability line (debounced 400 ms: "Checking availability…", "Available", "Already taken", "Couldn't check availability. You can still continue.", or the server's invalid message). Password field (obscured) with "At least 8 characters". Continue enabled when the username is non-empty, availability is not taken/invalid, and the password has 8+ characters.
2. **Email.** Email field with "We'll send a code to confirm it." Required checkbox "I am 18 or older and I agree to the Terms of Service and Community Guidelines." with both phrases as links (web `/terms` and `/community-guidelines` on `webUrl`, opened in the in-app browser view). Turnstile widget. Continue enabled with a token, the box ticked, a non-empty email, the account not yet created, and nothing pending; it requests the code.
3. **Code.** "Check your email", "Enter the 6-digit code sent to `<email>`.", Code field (numeric, 6 max, one-time-code autofill), "Create account" (enabled with a `codeSent` ticket, 6 characters, nothing pending). Below a divider: "Complete the check below to send a new code.", a second Turnstile widget, "Resend code" (needs a token) and "Change email".

`skipped` creates the account straight from card 2.

The password is held in memory only (the controller and the screen's text field); nothing is persisted.

## Flow rules (copied from `SignupFlow`)

- Card 1 Continue with no ticket moves to card 2. With a ticket (the user was sent back to card 1 by a handle or password refusal) it resubmits createAccount without a new code.
- Request code: a resend from card 3 goes to the address the code was sent to. The code field clears when the request starts. Each Turnstile token is used once; the widget is reset after every send.
- Once the account exists (`200`, or `AccountSetupIncomplete`) the flow is finished and every submit does nothing. After a `200` the sign-in runs at once for the handle the server returned; after `AccountSetupIncomplete` it runs when the user taps Log in.
- Change email drops the ticket and the code and returns to card 2.

## Error map (identical to web)

| Response | Card | Copy | Extra |
|---|---|---|---|
| any 429 | current | Too many attempts. Wait a minute and try again. | |
| code request `InvalidEmail` | 2 | That email address can't be used. | |
| code request `InvalidCaptcha` | 3 if on 3, else 2 | The verification check failed. Try again. | |
| code request other / network / bad body | current | Something went wrong. Try again. | |
| `HandleNotAvailable` | 1 | That handle is already taken. Choose another username. | availability → taken |
| `InvalidHandle` | 1 | That username can't be used. + server message | |
| `WeakPassword` | 1 | Choose a stronger password. + server message | |
| create `InvalidEmail` | 2 | That email address can't be used. | ticket dropped |
| `InvalidEmailCode` | 3 | That code is not correct. | |
| `ExpiredSignupTicket` / `InvalidSignupTicket` | 3 (codeSent) or 2 (skipped) | This code can no longer be used. Resend a new code or change your email. / Your sign-up timed out. Complete the check and continue again. | ticket dropped |
| `EmailAlreadyRegistered` | current | An account already uses this email. Log in instead, or use Forgot password on the sign-in page. | ticket dropped; Log in action |
| `AccountSetupIncomplete` | current | Your account was created, but signing in didn't finish. Log in to continue. | finished; Log in action |
| anything else | current | Something went wrong. Try again. | |

## After the account exists

The screen starts the app's existing native OAuth sign-in (`AuthProvider.signIn(handle)`) for the new handle, as web's mobile mode navigates to `/oauth/mobile/login?handle=`. On success the screen closes and the caller leaves as after a normal sign-in (the login screen returns to where sign-in started; the landing page goes to `/feed`). If the browser sheet is cancelled or sign-in fails, the card shows the web's `setupIncomplete` alert ("Your account was created, but signing in didn't finish. Log in to continue.") with a Log in action that runs the sign-in for the same handle again. The first-sign-in flow then runs from server state as today.

## Turnstile

Behind one interface, `TurnstileChallenge`, that builds a widget reporting `onToken(String)`, `onExpired()` and `onError()`, and offers `solveInBrowser()` as the fallback. The screen rebuilds the widget with a new key after each send, which resets it.

Default implementation `WebViewTurnstileChallenge` (`webview_flutter`): loads `<apiUrl>/m/turnstile.html`, which posts over the JavaScript channel `Turnstile`: the token on success, the sentinel `expired` when the token expires, and the sentinel `error` when the widget or its script fails. `expired` calls `onExpired`, which drops the held token, so Continue (card 2) and Resend (card 3) stay disabled until a new token arrives; `error` calls `onError`; any other non-empty message is the token. Per Cloudflare's WebView guidance: JavaScript unrestricted, DOM storage on (the Android default), user agent unchanged, and navigation allowed only to the page itself, `challenges.cloudflare.com`, `about:blank` and `about:srcdoc`. A main-frame load error or HTTP error (the page answers 503 without a site key) calls `onError`; the card then says the check couldn't load, with a Retry button that rebuilds the widget.

Fallback: the couldn't-load card also has "Verify in browser". It calls `solveInBrowser()`, which opens `<apiUrl>/m/turnstile-redirect?redirect_uri=social.coves:/callback&state=<state>` in the in-app browser sheet with the same options as sign-in (`FlutterWebAuth2.authenticate`, callback scheme `social.coves`). The state is 32 random bytes from `Random.secure`, base64url without padding. The page runs the widget and, on success, returns to `social.coves:/callback?turnstileToken=<token>&state=<state>`; after success it also shows a "Return to Coves" link to the same callback URL, in case the browser blocks the automatic return. The token is accepted only when the state matches exactly and the token is non-empty; it is then held exactly like a WebView token (used once). While it is held, the couldn't-load card shows "Verified in browser." in place of its message, Retry and Verify in browser; once the token is sent, the couldn't-load card returns. Closing the sheet (`CANCELED`) changes nothing. A callback without a matching state and token, or any other failure, leaves the couldn't-load card and shows a SnackBar "The verification check couldn’t be completed. Try again." A result is used only if the same card and the same Turnstile check are still current when it returns; otherwise it is dropped with no SnackBar. One browser solve runs at a time: Verify in browser is disabled while a request is in flight or the account exists, and while a solve is open Retry, Create account, Resend code, Change email, the footer Log in and system back are disabled. The backend page is the route `GET /m/turnstile-redirect`.

## Replaced code

The browser-session sign-up goes away: `CovesAuthService.createAccount` and its sign-up URL and timeout handling, `AuthProvider.createAccount`, `LoginScreen(startCreateAccount)` and the `/login?create=1` route parameter, `WebClientPaths.signUp`, and their tests. Login's Create account button opens `/signup` (its Log in pops back to login); the landing page's opens `/signup?from=landing`, whose Log in replaces sign-up with `/login`.

## Privacy

The sign-up client logs method, path and status only: no request or response bodies (they hold the email, password, code and ticket). Its paths are added to the private-path checks used by `mapDioException` and by the shared API client's log interceptor.

## Chunks

1. Models, constants and `SignupApiService` (unit tests against a Dio adapter).
2. `SignupController` (unit tests with fake_async: debounce, ticket reuse, error map, finished, resend address, sign-in hand-off).
3. `TurnstileChallenge` interface and the WebView implementation (`webview_flutter` dependency; navigation filter unit-tested).
4. `SignupScreen` and wiring: three cards, error alerts, links, back from card 2, landing/login entry points, removal of the browser sign-up (widget tests for each card and the error routing).

## Tests

- `test/services/signup_api_service_test.dart`
- `test/providers/signup_controller_test.dart`
- `test/widgets/turnstile_navigation_test.dart`
- `test/screens/signup_screen_test.dart`
- `test/screens/signup_navigation_test.dart`
- Emulator run against the `:8092` demo: create a real account, read the code from Mailpit, land signed in.

## Differences from web

- System back on card 2 returns to card 1 (web has no in-page back).
- The captcha-unavailable message says to check the connection and offers Retry, instead of web's "turn off blockers … or try another browser".
- After a cancelled sign-in the Log in action retries the native sign-in for the new handle instead of a link.
- While a request is in flight the screen cannot be left: system back does nothing and the footer Log in is disabled.
- The code field accepts digits only.
- Failures without specific copy (code request or create answered with the generic or setup-incomplete alert) and a failed sign-in after create (other than a cancel) are reported to Sentry with the action, status and error code only; never the email, handle, code, ticket or password.
