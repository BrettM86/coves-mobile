# Coves mobile

Flutter iOS/Android client for Coves. Global working rules are in `~/.claude/CLAUDE.md`; this file is project facts only.

Backend: `~/Code/coves`. Web client: `~/Code/coves-frontend`.

## Stack

Flutter + Dart. Navigation `go_router`, state `provider`, HTTP `dio` with interceptors, auth via atProto OAuth. Tokens go in `flutter_secure_storage`, settings in `shared_preferences`. Models use `freezed` + `json_serializable`.

```bash
mise exec -- flutter analyze                              # must pass with no warnings before a commit
mise exec -- dart format <changed .dart files>            # format changed Dart files before a commit (check changed files only; main has legacy unformatted files)
mise exec -- flutter test
mise exec -- dart fix --apply
```

## Layout

`lib/screens` route destinations, `lib/widgets` reusable components, `lib/providers` state, `lib/models`, `lib/services` API and auth clients, `lib/utils`, `lib/constants` config values (never hardcode URLs), `lib/config`.

## Rules that differ from defaults

- Tokens never go in `shared_preferences`.
- Session must survive an app restart and token refresh must be automatic.
- Deep links must work over both HTTPS and the custom scheme.
- Test on physical devices, not only emulators, for anything touching auth, deep links, or keyboard layout.
- Launch the app on a device with `adb shell am start -n social.coves.dev/social.coves.MainActivity` (prod: `social.coves/social.coves.MainActivity`), never `adb shell monkey`. Monkey injects a rotation event on every run and switches the phone's auto-rotate on.
- Menus, popovers and dropdowns must close when the user scrolls. They do so by listening to their `Scrollable` (`MenuAnchor` does this); tap-only dismissal is a recurring UX bug. Bottom sheets are out of scope for this rule.
