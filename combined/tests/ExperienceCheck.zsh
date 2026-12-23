#!/bin/zsh
set -eu
cd "${0:A:h:h:h}"
out=${1:-$(mktemp -d)}
app="$out/Test.app/Contents"
mkdir -p "$app/MacOS"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string local.saythru.tests.experience "$app/Info.plist"
plutil -insert CFBundleExecutable -string Test "$app/Info.plist"
plutil -insert CFBundleDevelopmentRegion -string en "$app/Info.plist"
src=full/codex-ime-dictation/translator
sed '/^@main/,$d' "$src/RelayApp.swift" > "$out/Test.swift"
cat combined/tests/ExperienceCheck.swift >> "$out/Test.swift"
files=("$src"/*.swift)
xcrun swiftc -whole-module-optimization -parse-as-library -swift-version 5 -target arm64-apple-macos13.0 -D SAYTHRU_COMBINED -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$out/cache}" "${(@)files:#*/RelayApp.swift}" "$out/Test.swift" combined/{GlobalDictationCompatibility,Experience}.swift lite/Sources/*.swift -o "$app/MacOS/Test"
for lang in en zh-HK zh-Hant zh-Hans ja ko; do
  mkdir -p "$app/Resources/$lang.lproj" "$out/$lang"
  plutil -convert binary1 -o "$app/Resources/$lang.lproj/Localizable.strings" "$src/Localizations/$lang.strings"
done
langs=${TEST_LANGS:-"zh-HK en zh-Hant zh-Hans ja ko"}
for lang in ${=langs}; do
  "$app/MacOS/Test" "$out/$lang" -AppleLanguages "($lang)"
done
