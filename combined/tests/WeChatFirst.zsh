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

src=full/codex-ime-dictation/translator
sed 's/application.bundleIdentifier == "com.tencent.xinWeChat"/application.bundleIdentifier == "local.saythru.tests.generic"/' "$src/DraftDestination.swift" > "$tmp/DraftDestination.swift"
grep -q 'application.bundleIdentifier == "local.saythru.tests.generic"' "$tmp/DraftDestination.swift"
echo 'struct SpeechWindow { let process:pid_t; let number:CGWindowID; let document:Int?; let title:Int? }' >> "$tmp/DraftDestination.swift"
xcrun swiftc "${opts[@]}" -D SAYTHRU_COMBINED "$tmp/DraftDestination.swift" "$here/WeChatFirst.swift" -o "$tmp/check"
"$tmp/check" "$tmp"
