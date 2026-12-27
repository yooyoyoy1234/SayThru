#!/bin/zsh
set -eu
here=${0:A:h}
root=${here:h:h}
cd "$root"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/saythru-input.XXXXXXXX")
trap '/bin/rm -rf "$tmp"' EXIT
app="$tmp/Editor.app/Contents"
mkdir -p "$app/MacOS"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string local.saythru.tests.generic "$app/Info.plist"
plutil -insert CFBundleExecutable -string Editor "$app/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app/Info.plist"
opts=(-swift-version 5 -parse-as-library -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$tmp/cache}")
xcrun swiftc "${opts[@]}" "$here/GenericEditor.swift" -o "$app/MacOS/Editor"
if [[ ${1:-} == --panel ]]; then
  src=full/codex-ime-dictation/translator
  testapp="$tmp/PanelTest.app/Contents"
  mkdir -p "$testapp/MacOS" "$testapp/Resources/zh-HK.lproj"
  plutil -create xml1 "$testapp/Info.plist"
  plutil -insert CFBundleIdentifier -string local.saythru.tests.panel "$testapp/Info.plist"
  plutil -insert CFBundleExecutable -string PanelTest "$testapp/Info.plist"
  plutil -insert CFBundleDevelopmentRegion -string zh-HK "$testapp/Info.plist"
  plutil -convert binary1 -o "$testapp/Resources/zh-HK.lproj/Localizable.strings" "$src/Localizations/zh-HK.strings"
  cat lite/Sources/Lite.swift "$here/InPlacePanel.swift" > "$tmp/PanelTest.swift"
  files=("$src"/*.swift)
  xcrun swiftc "${opts[@]}" -whole-module-optimization -D SAYTHRU_COMBINED "${(@)files:#*/RelayApp.swift}" combined/{GlobalDictationCompatibility,Experience}.swift lite/Sources/Policy.swift "$tmp/PanelTest.swift" -o "$testapp/MacOS/PanelTest"
  "$testapp/MacOS/PanelTest" "$tmp" -AppleLanguages '(zh-HK)'
else
  xcrun swiftc "${opts[@]}" -D SAYTHRU_LITE "$root/lite/Shared/DraftDestination.swift" "$here/GenericInput.swift" -o "$tmp/check"
  "$tmp/check" "$tmp"
fi
