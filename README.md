# Coves Mobile

Official iOS and Android client for [Coves](https://coves.social), a community forum platform built on [atproto](https://atproto.com).


## Toolchain & Setup

Tool versions are pinned in [mise.toml](mise.toml) and [Gemfile.lock](Gemfile.lock). See [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md) for full setup details, native dependency notes, and platform prerequisites (Android Studio / Android SDK, plus Xcode on macOS).

Quick start after installing [mise](https://mise.jdx.dev/getting-started.html):

```sh
mise trust
mise install --locked
mise exec -- gem install bundler -v 4.0.3
mise exec -- bundle config set --local path vendor/bundle
mise exec -- bundle install
mise exec -- flutter pub get --enforce-lockfile
```

Activate `mise` in your shell, or prefix commands below with `mise exec --`.

## Running the App

Environment selection is defined in [lib/config/environment_config.dart](lib/config/environment_config.dart) and resolves in this priority order:

1. `--dart-define=ENVIRONMENT=local|production`
2. `--dart-define=ENV=dev|local|prod|production`
3. `--flavor dev|prod` (Android only)
4. Default: `production` (`https://coves.social`), or `test` under host-side `flutter test`

### Against Production (`https://coves.social`)

```sh
# Android (prod flavor -> applicationId social.coves)
flutter run --flavor prod

# iOS (single Runner scheme; omit --flavor)
flutter run
```

### Against a Local Coves Backend

Android supports a `dev` flavor (`social.coves.dev`) so debug builds can be installed side by side with production.

On **Android**, forward the local backend ports first (repeat after each emulator boot or reconnect):

```sh
for p in 3001 3002 8080 8081; do adb reverse tcp:$p tcp:$p; done
flutter run --flavor dev --dart-define=ENVIRONMENT=local
```

On **iOS Simulator** (which connects to `localhost` directly and does not use Flutter flavors):

```sh
flutter run --dart-define=ENVIRONMENT=local
```

Optional error reporting via Sentry is disabled unless a DSN is passed at build time (`--dart-define=SENTRY_DSN=...`).

## Testing & Code Quality

```sh
# Static analysis (must be clean before committing)
flutter analyze

# Formatting check / auto-format
dart format --output=none --set-exit-if-changed .
dart format .

# Unit and widget tests
flutter test

# Release tooling tests (Ruby)
bundle exec ruby test/tool/release_test.rb
bundle exec ruby test/tool/fastlane_flutter_test.rb
```

### Git Hooks (Optional)

Pre-commit formatting/analysis and pre-push checks are configured in [lefthook.yml](lefthook.yml):

```sh
mise exec -- lefthook install
```

### Integration & End-to-End Tests

- **Flutter integration tests** live in `integration_test/` and run on a connected device or emulator.
- **Maestro UI flows** live in `.maestro/` and require a running local backend and device/emulator. See [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md) for Java and Maestro setup.

## Project Structure

```text
lib/
├── config/      # Environment and OAuth configuration
├── constants/   # Colors, typography, theme, upload & moderation constants
├── models/      # Data models (posts, comments, communities, profiles, etc.)
├── providers/   # State management (Provider / ChangeNotifier)
├── screens/     # Route destinations (auth, home, community, compose, moderation, settings)
├── services/    # API, auth, media, and caching services
├── theme/       # App theme extensions
├── utils/       # Link builders, rich-text helpers, handle parsers, formatters
└── widgets/     # Reusable UI components
test/            # Unit, widget, router, and Ruby tooling tests
integration_test/# On-device Flutter integration tests
.maestro/        # Maestro end-to-end UI flows
tool/            # Release script and Fastlane/Flutter build helpers
```

## Tech Stack

- **Framework**: Flutter & Dart (pinned in [mise.toml](mise.toml))
- **Routing**: `go_router`
- **State**: `provider`
- **Networking**: `dio` with auth refresh interceptors
- **Auth & Storage**: `flutter_web_auth_2`, `flutter_secure_storage` (tokens), `shared_preferences` (settings)
- **Media & Rendering**: `cached_network_image`, `video_player`, `image_picker`, `image_cropper`, `flutter_markdown_plus`, `flutter_svg`

## Repositories

| Repository | Purpose |
| --- | --- |
| [coves](https://tangled.org/bretton.dev/coves) | Go AppView, lexicons, and aggregators |
| [coves-frontend](https://tangled.org/bretton.dev/coves-frontend) | SvelteKit web client |
| **coves-mobile** (this repository) | Flutter mobile client |
| [tidepool](https://tangled.org/bretton.dev/tidepool) | Federation bridge |

Mobile source is available on [Tangled](https://tangled.org/bretton.dev/coves-mobile) and [GitHub](https://github.com/BrettM86/coves-mobile).

## Contributing & Security

See [CONTRIBUTING.md](CONTRIBUTING.md) for development workflow, tests, and pull request guidelines.

- Report bugs or propose changes through the [issue tracker](https://tangled.org/bretton.dev/coves-mobile/issues).
- Report suspected vulnerabilities privately using [SECURITY.md](SECURITY.md).

## Releasing

Official Google Play and App Store builds are automated with Fastlane and `tool/release`. See [RELEASING.md](RELEASING.md) for maintainer credentials, release steps, and store metadata management.

## Links

- Website: [coves.social](https://coves.social)
- Privacy Policy: [coves.social/privacy](https://coves.social/privacy)
- Support: support@coves.social

## License

Licensed under the [GNU Affero General Public License v3.0](LICENSE).
