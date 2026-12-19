#!/usr/bin/env bash
# Publishes the package to pub.dev, but only from an up to date, clean `main`
# that passes every check. A published version cannot be replaced.
#
# Usage:
#   tool/publish.sh            # run every check, then `flutter pub publish`
#   tool/publish.sh --dry-run  # run every check, then `flutter pub publish --dry-run`
#
# The drives of tool/run_e2e.py need devices and are not run here.
set -euo pipefail

cd "$(dirname "$0")/.."

fail() { echo "publish: $*" >&2; exit 1; }

mode="${1:-}"
case "$mode" in
  ""|--dry-run) ;;
  *) fail "unknown argument '$mode' (expected nothing or --dry-run)" ;;
esac

branch="$(git rev-parse --abbrev-ref HEAD)"
[ "$branch" = "main" ] || fail "on branch '$branch'. Publish only from main: merge the release into main first."

# With an override the checks below would test other code than users get.
for file in pubspec_overrides.yaml example/pubspec_overrides.yaml; do
  [ ! -e "$file" ] || fail "$file points to local packages. Delete it, run 'flutter pub get' and test again."
done

[ -z "$(git status --porcelain)" ] || fail "working tree is not clean. Commit or stash the changes first."

git fetch --quiet origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] ||
  fail "local main is not the same commit as origin/main. Pull or push first."

name="$(sed -n 's/^name:[[:space:]]*//p' pubspec.yaml | tr -d '[:space:]')"
version="$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml | tr -d '[:space:]')"
[ -n "$version" ] || fail "could not read the version from pubspec.yaml"

changelog_version="$(sed -n 's/^## //p' CHANGELOG.md | head -1 | tr -d '[:space:]')"
[ "$changelog_version" = "$version" ] ||
  fail "CHANGELOG.md starts with '$changelog_version' but pubspec.yaml says '$version'"

# 404 means that nothing was published under this name yet.
response="$(curl -sS -w '\n%{http_code}' "https://pub.dev/api/packages/$name")" ||
  fail "could not reach pub.dev"
case "${response##*$'\n'}" in
  200)
    published="$(python3 -c 'import json,sys; print("\n".join(v["version"] for v in json.load(sys.stdin)["versions"]))' \
      <<<"${response%$'\n'*}")" || fail "could not read the published versions from pub.dev"
    if grep -qxF "$version" <<<"$published"; then
      fail "$name $version is already on pub.dev. Bump the version first."
    fi
    ;;
  404) echo "publish: $name is not on pub.dev yet, this is its first release" ;;
  *) fail "could not read the published versions from pub.dev (HTTP ${response##*$'\n'})" ;;
esac

flutter pub get >/dev/null || fail "flutter pub get failed"
# pub.dev takes points off for unformatted files.
dart format --output=none --set-exit-if-changed lib test example/lib example/integration_test ||
  fail "some Dart files are not formatted. Run 'dart format .' and commit the result."
flutter analyze || fail "flutter analyze found problems"
flutter test || fail "a test failed"
[ -z "$(git status --porcelain)" ] || fail "the checks changed files. Look at 'git status' and commit them."

echo "publish: main @ $(git rev-parse --short HEAD), $name $version, all checks passed"

if [ "$mode" = "--dry-run" ]; then
  flutter pub publish --dry-run
else
  flutter pub publish
  echo "publish: done. Tag the release: git tag v$version && git push origin v$version"
fi
