# geo_corridor

## Publishing to pub.dev

- **Publish only from `main`**, with `tool/publish.sh` (or check first with
  `tool/publish.sh --dry-run`), not with `flutter pub publish` directly. The script refuses to run
  unless `main` is clean and up to date with `origin/main`, the version is new, `CHANGELOG.md` has
  the same version as `pubspec.yaml`, no `pubspec_overrides.yaml` is left, and formatting, analysis
  and unit tests pass.
- After publishing, tag the commit: `git tag v<version> && git push origin v<version>`.
- Claude: never publish to pub.dev yourself, and commit or push only when asked to. Leave the
  release to the maintainer.

## Releases

- A release bumps the version in `pubspec.yaml` and the top `CHANGELOG.md` heading together.
- When a release needs a new `geofence_foreground_service`, publish that first.
- Run the drives of `tool/run_e2e.py` on an Android emulator and an iOS simulator before a release.
- `.pubignore` replaces `.gitignore` for pub. Keep the two in sync when `.gitignore` changes.
