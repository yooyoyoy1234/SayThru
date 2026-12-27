#!/bin/zsh
# Maintainer only. Run in a private staging folder on a reviewed fresh build.
# Input: ./Intermediate.app. Never sign installed apps or downloaded binaries.
emulate -L zsh
setopt ERR_EXIT NO_UNSET PIPE_FAIL
umask 077
[[ $# == 0 && -O . && ! -e SayThru.app && ! -L SayThru.app ]] || exit 2
app="$PWD/Intermediate.app"
[[ -d $app && ! -L $app && -O $app ]] || exit 2
key="$HOME/Library/Application Support/SayThru/PublicSigning"
cert="$key/public.cer"
expected=1b469a29df60bcee545113621e9f5fb95a544d4a98109d63091ba1738baf6f14
[[ -f $cert && ! -L $cert && $(/usr/bin/shasum -a 256 "$cert" | /usr/bin/cut -c1-64) == $expected ]] ||
  { print -u2 'Missing or incorrect public release certificate'; exit 1; }
/usr/bin/openssl x509 -in "$cert" -inform DER -checkend 86400 -noout
pin=$(/usr/bin/shasum -a 1 "$cert" | /usr/bin/cut -c1-40)
id=local.codexskills.dictationrelay
info="$app/Contents/Info.plist"
[[ $(/usr/bin/plutil -extract CFBundleIdentifier raw "$info") == "$id" &&
   $(/usr/bin/plutil -extract CFBundleName raw "$info") == SayThru &&
   $(/usr/bin/plutil -extract CFBundleExecutable raw "$info") == DictationRelay ]] || exit 1
/usr/bin/codesign --verify --strict --all-architectures "$app"
/usr/bin/codesign -dv "$app" 2>&1 | /usr/bin/grep -x 'Signature=adhoc' >/dev/null
cpus=$(/usr/bin/lipo -archs "$app/Contents/MacOS/DictationRelay")
[[ $cpus == 'x86_64 arm64' || $cpus == 'arm64 x86_64' ]] || exit 1
/usr/bin/codesign --force --keychain "$HOME/Library/Keychains/login.keychain-db" --sign "$pin" --timestamp=none "$app"
/usr/bin/codesign --verify --strict --all-architectures -R "=identifier \"$id\" and certificate leaf = H\"$pin\"" "$app"
# Only promote a build with the pinned public identity.
/bin/mv -n "$app" "$PWD/SayThru.app"
[[ ! -e $app ]]
