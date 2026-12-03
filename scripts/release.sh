#!/bin/zsh
# Build a release zip for GitHub Releases and print the values for the Homebrew cask.
# Used locally and by .github/workflows/release.yml.
#
# Usage: scripts/release.sh
#   The version and build number come from project.yml
#   (MARKETING_VERSION and CURRENT_PROJECT_VERSION).
#   RELEASE_TAG is the tag being released (CI passes it):
#   must be v<version>.
set -euo pipefail
cd "$(dirname "$0")/.."

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
VERSION="$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)"
BUILD_NUMBER="$(sed -n 's/^ *CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' project.yml)"
BUILD=build/release
APP="$BUILD/Build/Products/Release/EEditor.app"
ZIP="dist/EEditor-$VERSION.zip"

[[ "$VERSION" =~ '^[0-9]+\.[0-9]+$' ]] || { echo "MARKETING_VERSION in project.yml is \"$VERSION\", not like 1.2."; exit 1; }
[[ "$BUILD_NUMBER" =~ '^[1-9][0-9]*$' ]] || { echo "CURRENT_PROJECT_VERSION in project.yml is \"$BUILD_NUMBER\", not a whole number."; exit 1; }
if [[ -n "${RELEASE_TAG:-}" && "$RELEASE_TAG" != "v$VERSION" ]]; then
  echo "Tag $RELEASE_TAG doesn't match MARKETING_VERSION $VERSION in project.yml (expected v$VERSION)."
  exit 1
fi
echo "==> EEditor $VERSION ($BUILD_NUMBER)"

# Tests needing game data skip unless the EEDITOR_*_DIR variables are set.
echo "==> Tests"
mkdir -p build
if ! swift test --package-path Packages/EEditorCore >build/test.log 2>&1; then
  tail -60 build/test.log
  echo "Tests failed (full log: build/test.log)."
  exit 1
fi
grep -E '^✔ Test run' build/test.log
echo "$(grep -c ' skipped: ' build/test.log || true) skipped"

echo "==> Build (universal, ad-hoc signed)"
rm -rf "$BUILD"
xcodegen generate --quiet
xcodebuild build \
  -project EEditor.xcodeproj -scheme EEditor -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$BUILD" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  | grep -E '^(error|warning: |\*\* BUILD)' | grep -v 'appintents' || true
[[ -d "$APP" ]] || { echo "build failed"; exit 1; }

echo "==> Verify"
codesign --verify --deep --strict "$APP"
echo "  EEditor: $(lipo -archs "$APP/Contents/MacOS/EEditor")"
# Ensure no debugging entitlement is present in the release build.
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  echo "EEditor.app has get-task-allow"
  exit 1
fi
BUILT="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist"))"
[[ "$BUILT" == "$VERSION ($BUILD_NUMBER)" ]] || { echo "the app says $BUILT, project.yml $VERSION ($BUILD_NUMBER)"; exit 1; }
echo "  version $BUILT"

echo "==> Package"
mkdir -p dist
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
# Don't leave the build copy registered: it would show up twice under Open With.
"$LSREGISTER" -u "$APP" 2>/dev/null || true
rm -rf "$APP"
SHA256=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

if [[ -n "${GITHUB_ENV:-}" ]]; then
  echo "ZIP=$ZIP" >> "$GITHUB_ENV"
  echo "SHA256=$SHA256" >> "$GITHUB_ENV"
  echo "VERSION=$VERSION" >> "$GITHUB_ENV"
fi

cat <<EOF

$ZIP
  sha256 $SHA256

To release, push the tag (the Release workflow builds, publishes and updates the cask):
  git tag v$VERSION && git push origin v$VERSION
EOF
