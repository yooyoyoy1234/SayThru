#!/bin/zsh
set -eu
root=${0:A:h}
target=$1
[[ ! -e "$target" && "$target" = *.app ]] || { print -u2 'Use a new .app output path';exit 1; }
d=$(mktemp -d)
trap '/bin/rm -rf "$d"' EXIT
build="$d/SayThru Lite.app"
common="$root/Shared"
sources=("$common"/{DraftDestination,HoldSpeech,RightHandShortcut,SystemHotKeys}.swift "$root"/Sources/*.swift)
exe="$build/Contents/MacOS/SayThruLite"
mkdir -p "$build/Contents/MacOS"
cp "$root/Info.plist" "$build/Contents/Info.plist"
jobs=()
for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -parse-as-library -O -D SAYTHRU_LITE -target "$arch-apple-macos13.0" -module-cache-path "$d/cache-$arch" "$sources[@]" -o "$d/$arch" &
  jobs+=($!)
done
for j in "$jobs[@]"; do wait "$j"; done
lipo -create "$d/arm64" "$d/x86_64" -output "$exe"
archs=$(lipo -archs "$exe")
[[ "$archs" == 'x86_64 arm64' || "$archs" == 'arm64 x86_64' ]] || exit 1
codesign -s - --timestamp=none --force "$build"
codesign --verify --strict --all-architectures "$build"
ditto "$build" "$target"
print "Built $target"
