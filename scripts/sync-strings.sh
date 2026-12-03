#!/bin/zsh
# Bring the String Catalogs up to date with the code:
# builds the app (which extracts every localizable string into .stringsdata
# files) and merges them into
#   EEditor/Localizable.xcstrings                                    (the app)
#   Packages/EEditorCore/Sources/EEditorCore/Localizable.xcstrings   (Core)
# Xcode does this itself when building in the IDE;
# command-line builds don't.
# Strings no longer in the code are marked stale, not removed.
#
# Usage: scripts/sync-strings.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BUILD=build/strings
echo "==> Build"
xcodegen generate --quiet
xcodebuild build -project EEditor.xcodeproj -scheme EEditor -configuration Debug \
  -destination 'generic/platform=macOS' -derivedDataPath "$BUILD" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  | grep -E '^(error|\*\* BUILD)' || true

INTERMEDIATES="$BUILD/Build/Intermediates.noindex"
sync() {  # catalog, build folder
  local files=("${(@f)$(find "$INTERMEDIATES/$2" -name '*.stringsdata' | sort)}")
  [[ -n "${files[1]:-}" ]] || { echo "no strings extracted for $2"; exit 1; }
  xcrun xcstringstool sync "$1" --stringsdata "${files[@]}"
  echo "  $1: $(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["strings"]))' "$1") strings"
}
echo "==> Sync"
sync EEditor/Localizable.xcstrings EEditor.build
sync Packages/EEditorCore/Sources/EEditorCore/Localizable.xcstrings EEditorCore.build
