# Contributing to Coves Mobile

Bug fixes, tests, and documentation improvements are welcome. For a new feature
or a change to auth, deep linking, moderation, or privacy behavior, open an
[issue](https://tangled.org/bretton.dev/coves-mobile/issues) to discuss it first.

Bug reports should include the platform and OS version, reproduction steps, the
affected app version or revision, and what happened versus what you expected.
Remove credentials, tokens, and personal data from logs. Report vulnerabilities
privately through [SECURITY.md](SECURITY.md).

## Development

Follow [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md) to install the pinned Flutter,
Dart, Ruby, and tooling versions via `mise`. Run `mise exec -- flutter test` to
verify your setup; host-side unit and widget tests need no external services.

Use an isolated worktree for feature work. From an up-to-date `main`:

```sh
git worktree add ../coves-mobile-my-change -b my-change main
cd ../coves-mobile-my-change
```

See [README.md](README.md#running-the-app) for running the app against
production or a local Coves backend stack.

## Tests & Checks

Start behavioral changes with a failing test where practical, and reproduce bugs
before fixing them. Put most coverage in unit and widget tests under `test/`;
use `integration_test/` and `.maestro/` flows for behavior that requires a
device or the local backend.

| Command | Runs |
| --- | --- |
| `flutter test` | Unit and widget tests (no external services) |
| `flutter analyze` | Static analysis (must pass with no warnings) |
| `dart format --output=none --set-exit-if-changed .` | Dart formatting check |
| `bundle exec ruby test/tool/release_test.rb` | Release script tests |
| `bundle exec ruby test/tool/fastlane_flutter_test.rb` | Fastlane/Flutter helper tests |

Optional Git hooks for formatting, analysis, and tests are configured in
[lefthook.yml](lefthook.yml) (`mise exec -- lefthook install`).

Test on physical Android and iOS devices — not only emulators or simulators —
for anything touching authentication, deep links, or keyboard layout. See the
checklist in [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md#native-verification).

## Code changes

- Keep changes focused. Leave unrelated cleanup for another pull request.
- Follow the project layout: route destinations in `lib/screens/`, reusable
  components in `lib/widgets/`, state in `lib/providers/`, data models in
  `lib/models/`, API and auth clients in `lib/services/`, environment and OAuth
  config in `lib/config/`, and constants in `lib/constants/` (never hardcode
  service URLs).
- Store auth tokens only in `flutter_secure_storage`, never in
  `shared_preferences`. Never log credentials, tokens, or personal data.
- Preserve session persistence across app restarts and automatic token refresh.
- Keep menus, popovers, and dropdowns closing on scroll (for example via
  `MenuAnchor` or listening to the enclosing `Scrollable`), rather than
  tap-only dismissal. Bottom sheets are exempt.
- Keep deep links working over both HTTPS and the custom `social.coves` scheme.
- Keep lockfiles (`mise.lock`, `pubspec.lock`, `Gemfile.lock`,
  `ios/Podfile.lock`, and both `Package.resolved` files) consistent, and update
  tests and documentation when changing behavior.

## AI-assisted contributions

AI and LLM tools are welcome. You are responsible for the changes you submit:
review properly, and run the relevant checks.

Keep pull requests focused and manageable to review. Around 1,000 changed lines
(additions plus deletions, including tests) is a guideline, not a hard limit.
Exclude generated files and lockfiles from that count. For larger changes,
consider splitting them into independently reviewable pull requests; if the
change needs to stay together, explain why in the description.

## Pull requests

Open a pull request against `main`. Explain the problem and what changed, link
any related issue, and list the checks you ran (including physical-device checks
when applicable). Say which checks failed or couldn't be run. Check
documentation links against the files in the repository.

Clean `flutter analyze`, Dart formatting, and passing `flutter test` are
required before merge (plus the Ruby tests when changing `tool/` or Fastlane
files). Maintainers review and squash changes into `main`.
