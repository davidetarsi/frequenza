# Contributing to Frequenza

Thanks for wanting to help! Bug reports, ideas and pull requests are all
welcome. This page explains how to get the app running and what a good pull
request looks like.

## Before you start

- **Small fixes** (a typo, a translation, an obvious bug): open a pull request
  directly.
- **Anything bigger** (a new feature, a change to how the radio behaves, a new
  dependency): [open an issue](https://github.com/davidetarsi/frequenza/issues/new/choose)
  first, so we can agree on the idea before you spend time on it.
- Issues labelled
  [`good first issue`](https://github.com/davidetarsi/frequenza/labels/good%20first%20issue)
  are a good place to start.

## Running the app

You need Flutter **3.38.5** (the version used in CI) with Android tooling,
plus Node.js and Python 3 for the checks below. No account, key or secret is
needed to run the app locally.

```bash
git clone https://github.com/davidetarsi/frequenza.git
cd frequenza
flutter pub get
bash tool/generate_l10n.sh
dart run build_runner build --delete-conflicting-outputs
flutter run --flavor dev
```

The `dev` flavor installs next to the store app and is signed with the debug
key. The `prod` flavor needs the release key, which only CI has.

Anonymous usage statistics stay off unless `TGA_API_KEY` and `TGA_SERVER_URL`
are passed at build time, so a local build sends nothing.

## Checks

Before opening a pull request, run the same script CI runs:

```bash
bash tool/check.sh
```

It regenerates translations and code, checks formatting, runs `flutter
analyze`, the workflow and tooling tests, and `flutter test`. Generated files
(`*.g.dart`, `*.freezed.dart`, translation keys) are committed: if the script
changes them, commit the changes too.

## How the code is organised

The code is feature-first: each folder in `lib/features/` holds one feature,
split into layers.

- **domain**: pure Dart, no Flutter, Riverpod or plugins. Models and states
  are Freezed classes. A flow with named states is a sealed Freezed type with
  pure transitions (`next(state, event)`); see
  `lib/features/radio/domain/radio_session.dart`.
- **application**: annotated Riverpod providers and controllers that run the
  side effects. Async reads and writes use `AsyncValue`.
- **data**: the implementations that talk to preferences, the database, the
  network and plugins, behind contracts defined in the domain.
- **presentation**: widgets show the state and send intents. They never reach
  storage or platform details directly.

Some more rules:

- Colours, typography, spacing, radii and durations live in `lib/ui/theme`.
  Widgets use those tokens, never raw values.
- Reuse the shared components in `lib/ui` before writing new ones.
- Every user-facing text and accessibility label goes in both
  `assets/translations/en.json` and `assets/translations/it.json`.
- New external services or dependencies need a concrete reason: please discuss
  them in an issue first.
- Never commit secrets, signing keys or local SDK paths.

## Branches and pull requests

1. Fork the repository and create a branch from **`develop`**, named after the
   change: `fix/short-description`, `feat/short-description`,
   `docs/short-description`.
2. Write commits in the
   [Conventional Commits](https://www.conventionalcommits.org) style:
   `fix(radio): …`, `feat(diary): …`. English or Italian are both fine.
3. Open the pull request against **`develop`**, never `main`: `main` only
   receives releases from `develop`.
4. Fill in the pull request template. Add screenshots when the UI changes.
5. CI runs the checks on every pull request. The maintainer reviews it, may
   ask for changes, and merges it when it is ready.

## License

By submitting a contribution you agree that it is released under the
[Mozilla Public License 2.0](LICENSE), the same license as the project.

The name **Frequenza** and its logo are not covered by the license.

## Code of conduct

Everyone taking part in this project follows the
[Code of Conduct](CODE_OF_CONDUCT.md).
