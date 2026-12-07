# PRD: content deep links and one-time-code sign-in callback

Status: draft 3 (after multi-model review, all six reviewers), 2026-12-05. Repos: `coves-mobile`, `coves` (backend and static site-association files). Code references are to `origin/main` of each repo and name functions, not lines.

Closes backlog issues `2026-09-05-mobile-oauth-custom-scheme-session-interception` (tracked in the project as security finding M1; "Verified High, confirmed finding #2" in the 2026-11-17 consolidated review of the 2026-11-13 scan) and `2026-09-05-mobile-content-deep-links-not-registered`.

## Problem

Two separate defects share the app's link handling.

1. **Sign-in callback leaks a reusable credential.** The backend's `handleMobileCallback` (`coves/internal/atproto/oauth/handlers.go`) seals a 548-day session token and serves an intermediate page (`mobileCallbackTemplate`) that opens `social.coves:/callback?token=<sealed token>&did=…&session_id=…&handle=…`. A custom scheme is not exclusive: on Android, when the browser has no Auth Tab support, any app that registers `social.coves` can receive that URL. The app (`CovesAuthService.parseCallbackUrl`, `CovesSession.fromCallbackUri`) accepts any callback with a `token` that arrives while a sign-in is in flight and checks no state, so a crafted callback fired during sign-in signs the user into an attacker's account (login CSRF). The backend also allowlists `https://coves.social/app/oauth/callback` as a redirect; no app can receive it, so a flow started with it puts the token in a URL the server logs.
2. **coves.social links never open the app.**
   - Android: `MainActivity` has only the launcher intent filter.
   - iOS: `Runner.entitlements` declares `applinks:coves.social`, but production and Apple's CDN serve an `apple-app-site-association` whose appID is the literal `TEAM_ID.social.coves` and whose only path is `/app/oauth/callback`. The real team ID is `Z4N56CL767`.
   - The app's post and community routes (`/post/:postUri` with an at-URI, `/community/:identifier`) do not match the web's `/c/…` paths, and `/u/<actor>` has no route. `/profile/:actor` matches, so without a parser `/profile/settings` would open as a profile.
   - Android `OAuthCallbackActivity` hands every `social.coves:` URI to the pending sign-in.
   - Back from a cold-opened screen: `ProfileScreen` calls `context.pop()` unconditionally, and post detail has a button fallback but no system-Back handling. Only `CommunityFeedScreen` handles both.

Already correct: production `assetlinks.json` carries `handle_all_urls` for package `social.coves` (the fingerprint must be confirmed to be the Play app-signing certificate). Outbound share links (`WebLinkBuilder`) already emit the canonical web URLs.

## Outcomes

- O1. The sign-in redirect carries no reusable credential. It carries a one-time code that is useless without a secret only the initiating app instance holds.
- O2. The app rejects a callback that does not belong to the sign-in it started, and stores no session from it.
- O3. Tapping a coves.social post, comment, community or profile link opens that content in the installed app on Android and iOS, cold and warm, signed in or signed out.
- O4. The same content opens through `social.coves:` custom-scheme links, and sign-in callbacks keep working.
- O5. Back (in-app arrow and system Back) from a deep-linked screen goes to the feed instead of doing nothing or leaving the app.

## Part A: one-time-code callback exchange

Protocol (PKCE-shaped, RFC 7636 S256):

1. Per `authenticate()` call, held in local variables only (never a shared field, never stored): `code_verifier` (32 bytes from `Random.secure`, base64url without padding, 43 characters), `code_challenge = base64url(SHA-256(code_verifier))`, and `app_state` (16 random bytes, base64url). All values are unpadded base64url (Dart's encoder pads by default; Go side uses `RawURLEncoding`).
2. App opens `/oauth/mobile/login?handle=…&redirect_uri=social.coves:/callback&code_challenge=…&code_challenge_method=S256&state=<app_state>`.
3. Backend (`HandleMobileLogin`): a request is legacy only when it carries none of `code_challenge`, `code_challenge_method` and `state`. A partial set is rejected. Otherwise the challenge must be 43 base64url characters with method `S256`, and the state 16 to 128 URL-safe characters; a malformed value redirects to the allowlisted `redirect_uri` with `error=invalid_request` and never falls through to legacy. Challenge and app state are stored as new `oauth_requests` columns (a migration, plus `MobileOAuthData` and the `MobileAwareStoreWrapper` save/get), written in the same `UPDATE` as the CSRF token and redirect URI. The dev resolver returns the `SaveAuthRequestInfo` error it discards today. The OAuth `state` that keys the row is unchanged; the app's value is `app_state` in schema and code and is only echoed, never checked, by the server.
4. On a successful PDS callback for a flow whose row has a challenge, after the existing cookie, binding and server-CSRF checks pass (the point where `handleMobileCallback` runs today), the backend does not seal a token. It writes a row in a new `oauth_mobile_codes` table: SHA-256 of a 32-byte random code, account DID, session ID, verified handle, the challenge, expiry 120 seconds. It serves the existing intermediate page pointing at `social.coves:/callback?code=<code>&state=<app_state>`. If the insert fails, it deletes the OAuth session and redirects with `error=server_error`.
5. Error redirects (`redirectMobileError`) carry `state=<app_state>`.
6. App requires `state` to equal its `app_state` before it reads anything else, including `error` (so a forged `error=access_denied` cannot pose as a cancel). On mismatch or absence it throws, stores nothing and does not call the backend. It then calls `POST /oauth/mobile/token` with JSON `{code, code_verifier}` through the auth service's own Dio (no body-logging interceptor).
7. Backend consumes the code atomically (`DELETE … WHERE code_hash = … RETURNING`), checks expiry and `S256(code_verifier) == challenge` in constant time, then seals and returns `{sealed_token, did, session_id, handle}`. Code and verifier outcomes (unknown, expired, replayed, wrong verifier) all return `400 invalid_grant`; store or seal faults return 5xx; the limiter returns 429. A wrong verifier for a live code means the code was intercepted: the backend deletes the OAuth session named by that code row (`did` and `session_id`, never by DID alone) and logs it at warn. A seal failure after consumption also deletes the session. The existing OAuth cleanup job (`startOAuthCleanupJob`) deletes expired code rows and, in the same statement's `RETURNING did, session_id`, the OAuth sessions they name, since no client ever held a token for them; a redeem racing the sweep is safe because both delete the code row atomically.

Endpoint rules: `Content-Type: application/json` only; body capped at a few KB; verifier 43 to 128 characters of the RFC 7636 alphabet; no CORS middleware; `Cache-Control: no-store`; its own per-IP limiter (20 per minute, same as refresh, separate bucket). Code, verifier and token are never logged, nor hashes of them; the server logs the failure reason.

App rules:

- A challenge flow ignores any `token` parameter and never falls back to token-in-URL delivery.
- State mismatch, code rejected (400), and redemption network or 5xx failure are distinct exception types with their own user messages ("Sign-in was interrupted. Please try again.", "Sign-in expired. Please sign in again.", "Couldn't finish signing in. Try again.") and are reported to Sentry from both `signIn` and `reauthenticate`, with which callback parameters were present (never their values).
- `redactSensitiveParams` also redacts `code` and `state`, anchored to a parameter boundary.
- iOS uses the same protocol even though `ASWebAuthenticationSession` already returns the callback only to the app that started it.
- The Turnstile browser fallback (`social.coves:/callback?turnstileToken&state`, on `prd/prd_turnstile_fallback` and the native sign-up branch, both unmerged) is unchanged. It is told apart from a sign-in callback by the `turnstileToken` parameter, and each is delivered only to the operation that is pending.

Backend removals: the `https://coves.social/app/oauth/callback` entry in `baseMobileRedirectURIs`, the `/app/oauth/callback` route and `HandleMobileDeepLinkFallback`, the Caddy matcher entry, and the shadowed Go well-known handler's entry for it. No client uses them and they log tokens.

Legacy clients: store builds already installed send no `code_challenge`. Decision D1 covers what the backend does for them.

Not changed by this PRD:

- A malicious app can still open its own browser sign-in and receive its own callback. Only a verified `https` redirect binds the redirect to the app's signing identity (decision D2).
- A callback that arrives after Android killed the app process is dropped, as today; the user signs in again.
- A lost redemption response leaves the OAuth session row behind until its normal expiry, as a lost callback does today (`2026-11-09-oauth-callback-failures-leave-orphan-sessions`). Sessions are deleted locally, not revoked at the PDS.

## Part B: content links

Supported URLs, mirroring `WebLinkBuilder` and the web's alias forms:

| Web path | App destination |
| --- | --- |
| `/c/<community>` | community feed |
| `/c/<community>/post/<owner>/<rkey>` | post detail |
| `/c/<community>/post/<owner>/<rkey>/comment/<commenter>/<crkey>` | post detail focused on the comment |
| `/profile/<actor>`, `/u/<actor>` | profile |

`<community>` is a name, `name@origin`, a DNS handle or a DID (the web's `handle` matcher). `<owner>`, `<commenter>` and `<actor>` are a handle or DID. Everything else on coves.social stays in the browser.

App:

- `WebLinkParser` in `lib/utils`, the inverse of `WebLinkBuilder`. Accepted input: a URI whose scheme, host and port equal those of `EnvironmentConfig.current.webUrl` (host compared lowercased, no userinfo), or the single-slash custom-scheme form `social.coves:/<web path>` with no authority. Each segment is decoded once and validated against the handle, DID, community or rkey grammar; decoded `/`, `?`, `#`, `\`, control characters, `.` and `..` are rejected. Output is a typed destination (one of the four above), "unsupported", or "malformed". Router locations are built from validated parts with `Uri(pathSegments:)`, never by interpolating raw segments.
- Every location delivered by the platform goes through the parser. It can only yield the four read-only destinations; it never yields `/settings`, `/modlog`, `/login`, the legal screens or any other raw route, and no link performs a write or opens a composer. The app's raw routes stay reachable from outside only in non-release builds, which the Maestro flows use. `flutter_deeplinking_enabled` (Android) and `FlutterDeepLinkingEnabled` (iOS) are set explicitly; no link plugin is added.
- Resolution happens in the destination's loader, not in the router redirect. Handles resolve through `CovesApiService.resolveHandle` (the Coves backend; never `handleResolverUrl` or a public Bluesky endpoint). A post is found by asking the backend for both `at://<ownerDid>/social.coves.community.postv2/<rkey>` and the legacy `at://<ownerDid>/social.coves.community.post/<rkey>` in one call, as the web's `fetchPostByOwner` does. A comment focus is `at://<commenterDid>/social.coves.community.comment/<crkey>`; an unresolvable commenter opens the post without a focused comment. The `<community>` segment of a post link is not used for lookup.
- Failure states: unknown handle (400/404) shows "This link's author could not be found" with a way to the feed; network or 5xx shows the existing retry state and retry re-runs resolution; a missing post shows the existing Post Not Found; a missing or hidden comment opens the post at the top, per the existing focus contract. A malformed or unsupported custom-scheme link goes to `/feed` (never the landing screen through `errorBuilder`) with "This link can't be opened in the app", and records a Sentry message with the path template only.
- A claimed but unsupported `https` path (Android cannot exclude `/c/<x>/settings` below API 35) routes to `/feed` and then opens the URL, rebuilt from the configured web origin and the validated path, in the browser by a launch that cannot resolve back to the app (browser-package-targeted on Android; a plain Custom Tab intent can). Verified on a device with the links enabled.
- Gates: while auth and legal state load, the router shows the loading screen instead of building the linked screen. If the EULA or community-guidelines gate redirects, the typed destination is kept and followed after both are accepted. It is held in an object that outlives `CovesApp.build` (which calls `createRouter` on each build today), and consumed once. A link that arrives while a sign-in is in progress is held until the sign-in finishes. Signed out, the content opens without sign-in.
- Back: `ProfileScreen` (only when opened with an actor; as the shell's profile tab it must not install its own `PopScope`) and post detail (loading, error and loaded states) adopt `CommunityFeedScreen`'s `_goBack` plus `PopScope` pattern. The loaded post gets a leading back control when it is the only route (it has none today, which strands iOS users).
- Warm start: a link that arrives while the app is running is pushed on top of the current stack, so an open composer or scroll position is not discarded and Back returns to it.

Android:

- A `src/prod/AndroidManifest.xml` overlay (no such source set exists yet) adds to `MainActivity` a filter with `android:autoVerify="true"`, action `VIEW`, categories `DEFAULT` and `BROWSABLE`, scheme `https`, host `coves.social`, path prefixes `/c/`, `/profile/`, `/u/`. The dev flavor gets no `https` filter.
- `OAuthCallbackActivity` inspects the URI before touching `FlutterWebAuth2Plugin.callbacks`. Only an exact sign-in callback (scheme `social.coves`, no authority, path `/callback`) completes the pending operation and starts the response-handling intent. Any other `social.coves:` URI is passed to `MainActivity` in a new explicit `ACTION_VIEW` intent, copying no extras, and never touches the pending sign-in. It is started in the existing app task when there is one (as `findAuthTask()` does for sign-in) so the running engine receives `onNewIntent` instead of a second `MainActivity` being created in the callback's task, and in a new task otherwise. Android cannot match the hostless `social.coves:/callback` by path in the manifest, which is why this routing is in code. The backend allowlist is reduced to `social.coves:/callback`.
- `assetlinks.json` lists only the Play app-signing certificate; confirm the current fingerprint is that one. A future F-Droid build is signed with F-Droid's key unless builds are reproducible, so its coves.social links would open the browser until its fingerprint is added; that is a decision for when F-Droid is taken on, and it matters more if D2 is ever built. Part A does not depend on the signer or the store.

iOS:

- `apple-app-site-association` `applinks.details` uses `"appIDs": ["Z4N56CL767.social.coves"]` (the current schema; no `apps` key) with `components`: exclusions first (`/c/*/settings`, `/c/*/settings/*`, `/c/*/rss`, `/profile/settings`, `/profile/settings/*`, `/profile/blocks`, `/profile/blocks/*`, `/profile/media`, `/profile/*/rss`, `/u/*/rss`), then `/c/*`, `/profile/*`, `/u/*`. The exclusions are exact segments so handles such as `settings.coves.social` still open in the app. The `/app/oauth/callback` entry is removed. `*` also matches `/`, so deeper unsupported paths are still claimed and the unsupported-path fallback applies on iOS too.
- Custom-scheme content links arrive through the existing `social.coves` URL type.

Backend static files: both `.well-known` files are also edited by `fix/password-manager-site-association` (webcredentials). This work branches from `origin/main` of each repo after the turnstile fallback, site-association and mobile password-save work have merged, in that order, and adds only the `applinks` change. The mobile password-save and native sign-up branches rewrite `authenticate()` and edit the manifest, entitlements and `main.dart`, so the mobile chunks must start from their merged tip. The backend migration is numbered after the latest on `origin/main` (114 today).

## Rollout

1. Backend deploy: token endpoint and challenge support, legacy path per D1, removals. Needs Bretton's OK. The `apple-app-site-association` is not changed yet.
2. Release gate: before the app is submitted, production `POST /oauth/mobile/token` answers 400, not 404. After the app ships, the backend cannot be rolled back past Part A.
3. App release with Part A and Part B.
4. After the new iOS build is live in the App Store, deploy the corrected `apple-app-site-association` (needs Bretton's OK). The store build already declares `applinks:coves.social`, so publishing the file earlier would send coves.social links into the current build, which shows the landing screen for them. iOS installs that never update will do that from this step on. Apple's CDN can take a day or more to pick up the file; devices fetch it at install or update.
5. Legacy path removal per D1.

## Verification

- Backend, against real Postgres and the local PDS (dev resolver path included): exchange succeeds once; replay, expired code and wrong verifier fail with 400, and after a wrong verifier the session is gone; a flow without a challenge never yields a code; a malformed challenge never yields a token URL; error redirects echo the app state; non-JSON bodies are rejected. `make ci` passes.
- App host tests: parser table (every alias form, DNS-handle communities, handles beginning `settings`, traversal and encoded-separator segments, wrong host, userinfo, double-slash custom scheme, unsupported paths); state mismatch and forged `error` store no session; `token=` is ignored; redaction; router cold and warm resolution through both legal gates; back from each destination; raw routes unreachable from external links in release mode.
- Android emulator and the physical S26: `am start -a android.intent.action.VIEW -d <url>` with no component for each link type, cold and warm; `pm get-app-links social.coves` shows `verified`; sign-in on Chrome (Auth Tab) and Firefox (fallback); a custom-scheme content link while the sign-in tab is open leaves sign-in working; the dev flavor installed alongside acts as the competing `social.coves` handler and receives at most a code it cannot redeem; an unsupported claimed path opens the browser and does not loop; a web sign-in in Chrome that ends on a `/c/…` page.
- A link tapped in another app (a messaging app, not `am start`, which always adds `NEW_TASK`) with Coves already running opens in the running instance, not a second one. App Links verification is checked on a Play-signed build (internal testing track); an upload-key APK will not verify.
- iOS: simulator for custom-scheme links and routing; Part A sign-in on a physical iPhone against the deployed backend; universal links on a physical iPhone after the association file is deployed.

## Out of scope

- Stripping callback query strings from Caddy and chi access logs (`2026-09-04-oauth-tokens-and-codes-in-access-logs`). After Part A the logged value is a one-time code that is useless without the verifier; legacy token URLs remain in logs for the D1 window.
- Web "Open in app" banners, deferred deep links for users without the app, notification-tap routing.
- Shortening the 548-day sealed-token lifetime.

## Proposals recorded, not in scope

Each needs approval before it is built.

- **Idempotent redemption.** Prevents: a lost token response forcing a full re-sign-in (password retyped). Smaller alternative: none; today's behaviour on a lost callback is the same. Added work: about half a day.
- **Revoke at the PDS when a session is deleted for a wrong verifier or an expired code.** Prevents: an unused refresh grant staying valid at the PDS. Smaller alternative: local deletion only, as specified. Added work: a few hours.
- **Survive Android process death during sign-in.** Prevents: a silent failed sign-in on low-memory phones. Smaller alternative: a "Sign-in didn't finish" message when a callback arrives with nothing pending. Added work: one to two days (verifier in secure storage with a short lifetime).
- **Match the redeemed account to the typed handle.** Prevents: login CSRF by someone reading server access logs in real time. Smaller alternative: none needed while log access implies a compromised server. Added work: a few hours, with a risk of false rejections.

## Decisions (Bretton, 2026-12-06)

- **D1. Sign-in on app versions already installed: decided (a).** The backend keeps token-in-URL delivery only for requests with none of the new parameters until 30 days after the new app is live in both stores. After that `/oauth/mobile/login` answers them with an "update Coves" page before any PDS redirect. Old builds still accept a forged callback until they update.
- **D2. Verified `https` sign-in redirect: deferred.** It needs Android Auth Tab plus a fallback for browsers without it, and iOS 17.4 or later while the app's deployment target is 15.0.

## Chunks

1. Backend: challenge and state on mobile login, migration, `oauth_mobile_codes`, token endpoint, state on error redirects, dev-resolver parity, removals.
2. App: verifier/challenge/state generation, state check, code redemption, typed errors, redaction.
3. App: `WebLinkParser`, loader-side resolution, gates and pending destination, unsupported-path fallback, back handling.
4. Android manifest overlay and callback-activity routing; iOS and backend association file.
5. Device verification on emulator, simulator and physical phones.

## Implementation notes (backend, coves)

Built by /prd-loop on home-pc, 2026-12-06. Integration branch `prd/prd_deep_links_and_callback_exchange` (pushed to knot and GitHub), off origin/main 5d9a445d; `make ci` green at the tip. Not merged, not deployed.

- 01 Remove the https mobile callback redirect — 6e397e24
- 02 One-time-code exchange for mobile sign-in — 2ca73819
- 03 Sweep expired mobile sign-in codes and their sessions — 8e92fe5a

Notes still true of the landed code:
- Migration 115 (`115_mobile_oauth_codes.sql`): `oauth_requests.mobile_code_challenge`, `mobile_app_state`, table `oauth_mobile_codes(code_hash PK, did, session_id, handle, code_challenge, expires_at, created_at)`. Migrations 116+ must add a `MigrateDownOne(..., 115)` line before the 58 T1 rollback call sites.
- `POST /oauth/mobile/token`: 415 non-JSON, 413 over 4 KiB, 400 invalid_request for a malformed body or verifier outside `^[A-Za-z0-9._~-]{43,128}$`, 400 invalid_grant for unknown/expired/replayed code or wrong verifier, 500 on store or seal faults, 429 from its own 20/min per-IP limiter; always `Cache-Control: no-store`, no CORS. Response JSON: `sealed_token`, `did`, `session_id`, `handle`.
- A wrong verifier, an expired-code redemption, and a seal failure delete the OAuth session named by the code row. The hourly OAuth cleanup job (and its startup run) deletes expired code rows and their sessions in one statement.
- Mobile login rejects any query that `url.ParseQuery` errors on, legacy requests included (reviewed as acceptable under D1). Legacy requests with none of the three parameters keep token-in-URL delivery.
- Every mobile callback renders the intermediate HTML page; the Go AASA handler serves `"paths": []`. The static `.well-known` files are untouched (rollout step 4).
- Refusal reasons are in log message literals because the production `NewOAuthLogHandler` drops non-allowlisted attributes.

Still open:
- Known, outside this PRD: chi's access logger records the `/oauth/mobile/login` query (app `state`, `code_challenge`) and the PDS `code` on `/oauth/callback` (backlog issue 2026-09-04-oauth-tokens-and-codes-in-access-logs).
- Pre-existing: `mobileCallbackTemplate`'s meta-refresh URL renders as `#ZgotmplZ` for the `social.coves:` scheme; the script redirect works.
- Deferred review suggestions: stale `docs/SECURITY_MODEL.md:104` and allowlist/Universal Links comments in `handlers.go`/`universal_links.go`; untested callback-time allowlist re-check; cleanup-job comments and boot error text don't mention mobile codes; cleanup test expiries are ±2 h around now.
- D1 cutoff (answer legacy no-parameter requests with an "update Coves" page) after the 30-day window.
- origin/main has moved 2 commits (d38c167c, 585dd56b) since the base; the Caddyfile conflicts with fix/password-manager-site-association on the @appview matcher line.

## Implementation notes (app, coves-mobile)

Built by /prd-loop, 2026-12-07. Integration branch `prd/prd_deep_links_and_callback_exchange`, off origin/main 6171679; chunk 01 built attended. Not merged, not pushed.

- 01 Challenge sign-in (PKCE challenge and one-time code) — 1afb6e4
- 02 Back from linked screens — 6ef1fc8
- 03 Web link parser and router entry — cb57550
- 04 Post and comment links — f400b6e
- 05 Link gates and pending destination — 468757f
- 06 Platform link delivery — f785318
- Sync with origin/main (native sign-up, community creation) — merge ffd9ce8
- `dart format` of `web_link_parser.dart` — 124603e

Notes still true of the landed code:
- Every scheme-bearing platform location is classified by `_PlatformLinkRouteInformationParser` (`platformLinkRouterConfig`, `lib/utils/platform_link_routing.dart`) before go_router matches it; there is no onEnter hook or redirect branch for links. Cold: parse to the resolved location, or `/feed` plus a message plus one report. Warm: keep the current screen, then a microtask pushes the location or goes to `/feed` and reports. After each parse a `neglect` report replaces the provider's raw platform URI. New link kinds extend `WebLinkParser` result types and this wrapper; there is no other entry path. Router locations are built with `Uri(pathSegments:)` from validated parts.
- `allowExternalRawRoutes` defaults to `!kReleaseMode`, so debug and profile builds still open raw routes from external links; release does not.
- `WebLinkParser._isActor` rejects any `%` left after the single decode. An undecodable query on a raw route is unopenable.
- `lib/utils/route_information_observer_errors.dart` drops only a FormatException from `widgets library` with context `while dispatching notifications for WidgetsBindingObserver.didPushRouteInformation` (chained in `main()` after `SentryFlutter.init`). Router tests assert exact observer error counts (warm invalid escape: 3).
- Handle resolution goes through `CovesApiService.resolveHandle` only.
- `/post/<owner>/<rkey>[/comment/<commenter>/<commentRkey>]` opens `PostDetailLoader.byOwner`. A `getPosts` 400 shows Post Not Found; a commenter resolve failure opens the post unfocused.
- ProfileScreen (with `actor`) and PostDetailLoader carry CommunityFeedScreen's PopScope: `canPop: ModalRoute.canPopOf(context) ?? false`, re-checked on pop before `context.go('/feed')`. A sole-route PostDetailScreen shows `BackButton(onPressed: _goBack)`.
- Sign-in holds are tracked by `SignInProgressTracker`; the login screen, sign-up screen and sign-in-again dialog wrap their sign-in calls with it. Any new sign-in UI must call `track`. Only the latest held link is kept, and it opens whatever the sign-in's outcome (Q-05a, Q-05b).
- Turnstile fallback callbacks (`social.coves:/callback?turnstileToken&state`) use the same exact URI as sign-in callbacks and are told apart by `turnstileToken`; each goes only to the operation that is pending.
- Test traps: `find.byType(PopScope)` never matches (runtime type `PopScope<Object?>`), use `find.byWidgetPredicate((w) => w is PopScope)`; sole-route Back assertions must also check `router.canPop()` is false.
- Maestro: `d9_linked_profile_post_back`, `d10_parser_links` (start the flow, fire the link ~8 s later; the 4 s SnackBar is gone before Maestro attaches), `d11` for post and comment links.

Design decisions made during the build:
- Android: links reach the running app through `OAuthCallbackActivity`, which hands the URI to the live Flutter engine (`pushRouteInformation` plus move to front); `startActivity` only when no engine is live. No `CLEAR_TOP` or `singleTask` over the auth activity, so a link opened mid sign-in does not start a second MainActivity or cancel the sign-in. The exact sign-in callback (scheme `social.coves`, case-sensitive, no authority, path `/callback`, no dot segments) keeps the old completion branch.
- The `https://coves.social` App Links claim is on the receiver activity, prod flavor only. An unsupported https path opens in the browser (iOS: `inAppBrowserView`, to avoid a universal-link loop) with no in-app message and one report carrying the path template.
- MainActivity ignores Flutter's `route`, `cached_engine_id`, entrypoint and `background_mode` extras, destroys its engine with the host regardless of `destroy_engine_with_activity`, drops foreign intent data, and passes no intent shell args in release.
- An unopenable link during a sign-in hold shows the message only: no navigation, and a held good link is not replaced.
- A link held during a warm sign-in is pushed once, after the login or sign-up route has left (checked per frame, 10-frame fallback), not with a redirect `go`, so composer drafts under the sign-in-again dialog survive.
- Sign-in errors map to messages through typed exceptions: a missing or wrong `state` is "Sign-in was interrupted"; a token endpoint 400 (`invalid_grant` or `invalid_request`) is "Sign-in expired"; every other redemption failure (429, 413, 415, 5xx, network, a callback with no code, including a token-only callback) uses the redemption-failed copy. The code is sent once, never retried (`noRetryKey`, connection timeout included).
- `handle` is optional in the 200 body; a 200 with an empty or missing handle still signs in, because the code is already spent.
- Sentry gets allowlisted callback parameter names only, never values or unknown names.

Still open (deferred review findings):
- (05) An unopenable link arriving in the frames after a sign-in finishes, before the held link is released, still runs `go('/feed')` and discards the stack under the held link. Fix: in the `location == null` branch, only report when a link is held.
- (06) Opaque and backslash callback aliases (`social.coves:x/../callback`, `social.coves:/x\..\callback`) pass Kotlin and still reach go_router's `/callback` route (signed out: `/login`; signed in: stack replaced with `/feed`). Root fix: route to `/callback` only when the raw string is exactly `social.coves:/callback?…`; everything else goes through the parser.
- (06) `MainActivity` tracks one live instance in a single `WeakReference`; a second instance's destroy clears it and the next link can be lost. `OAuthCallbackActivity` with an explicit intent and no data still runs the response-handling branch (pre-existing). A link pushed after the engine starts but before the Router mounts is dropped (pre-existing). A failed browser launch for an unsupported path gives no feedback.
- (05) A sign-out hold whose destination equals the current screen is consumed and the user lands on `/login`. A router rebuilt inside the release window pushes the held link on the detached router (low risk).
- (03) The observer error filter matches by dispatch context, not by the decode failure.
- (01) Duplicate Sentry capture in LoginScreen for one sign-in failure.
- Pre-existing, debug only: `restoreSession()` prints `Session restored: $session`, and `CovesSession.toString()` includes `sessionId`.

Physical and device checks still owed:
- S26: Back from linked profile and post links, custom scheme and https, arrow and system Back to the feed (chunk 02).
- Prod flavor on a matching-key or Play-signed build: https coves.social App Links cold and warm, `pm get-app-links` shows `verified`, unsupported-path browser fallback without a loop, raw-route and explicit-intent (`--es route`, schemeless data) checks on release.
- Firefox and Samsung Internet sign-in with a content link opened mid sign-in, and the sign-in tab closing afterwards.
- Comment highlight visibility on a real screen (the tint is subtle).
- Sign-up ending signed in through the code exchange (the local stack has no `/m/turnstile.html`).
- Sign-in-again dialog with a genuinely expired session.
- iOS: ASWebAuthenticationSession sign-in against the deployed backend; universal links, including the unsupported-path fallback, after the AASA deploy.
- Release verification before submission (PRD Verification): the dev flavor intercepting a prod-flavor callback receives `code` and `state` and no token; redeeming that code without the initiating verifier answers `400 invalid_grant` and the named session is gone.

Rollout reminder: the backend token endpoint must be live and production `POST /oauth/mobile/token` must answer 400, not 404, before the app is submitted. Deploy the corrected AASA only after the new iOS build is live. D1: legacy token-in-URL delivery stays for 30 days after the new app is live in both stores, then the legacy path is removed.
