#!/bin/zsh
# Launch a synthetic editor. Requires existing Accessibility permission.
# No input device, external service or clipboard content is used.
set -eu
here=${0:A:h}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/saythru-direct.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
bundle="$tmp/Editor.app/Contents"
mkdir -p "$bundle/MacOS"
plutil -create xml1 "$bundle/Info.plist"
plutil -insert CFBundleIdentifier -string local.saythru.fixture.direct "$bundle/Info.plist"
plutil -insert CFBundleExecutable -string Editor "$bundle/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$bundle/Info.plist"
swiftc -parse-as-library -swift-version 5 "$here/../../lite/Tests/Editor.swift" -o "$bundle/MacOS/Editor"
src="$here/../codex-ime-dictation/translator"
extra=()
if [[ ${1:-} == --speech ]]; then
  say -v Sinji -r 160 -o "$tmp/input.aiff" '請問最近嘅車站喺邊度？'
  extra=(-D SPEECH_FIXTURE "$src"/{HoldSpeech,SpeechRevision,TranslationEngine,CodexTranslation,TargetLanguagePicker}.swift)
fi
swiftc -swift-version 5 -whole-module-optimization "${extra[@]}" "$src/DraftDestination.swift" "$here/DirectDelivery.swift" -o "$tmp/check"
"$tmp/check" "$tmp"
