# Notes for Claude

- The Dart package `ar_rest_api_client` is in `src/`. Run all commands there:
  `dart pub get`, `dart format .`, `dart analyze --fatal-infos`, `dart test`.
  CI checks formatting, so format after every edit.
- The repository root holds only README, LICENSE, CLAUDE.md, `.github/` and
  `docs/`. Source code always goes under `src/`.
- Pure Dart, no Flutter dependency. Keep `dart:io` behind conditional imports
  so the package still compiles for web.
- Dependents (`Print3dServer.Dart`, `LexwareOfficeClient.Dart`) use the package
  by composition. Do not design for inheritance like the C# `RestApiClient`.
- Never log or put secrets (API keys, tokens, passwords) into exception
  messages, `toString()` or recorded fixtures.
- Public API is documented with `///` (very_good_analysis). Keep
  `packageVersion` in `lib/src/package_info.dart` in sync with `pubspec.yaml`
  and add an entry to `CHANGELOG.md`.
- Reference implementation: https://github.com/AndreasReitberger/RestApiClientSharp
- Workflow: English GitHub issue first (type Task or Feature, assigned to
  AndreasReitberger, current milestone), branch `<issue number>-<title slug>`,
  PR with `Closes #<n>` assigned to AndreasReitberger. One issue at a time:
  wait for the merge before starting the next one.
