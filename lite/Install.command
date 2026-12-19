#!/bin/zsh
set -eu
umask 077
src="${0:A:h}/SayThru Lite.app"
dest="$HOME/Applications/SayThru Lite.app"
check() {
  [[ -d "$1" && ! -L "$1" && ! -L "$1/Contents" && ! -L "$1/Contents/MacOS" &&
     -x "$1/Contents/MacOS/SayThruLite" && ! -L "$1/Contents/MacOS/SayThruLite" &&
     "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist")" == app.saythru.lite ]] &&
     codesign --verify --strict --all-architectures "$1"
}
check "$src" || { echo '請完整解壓 SayThru Lite 安裝包。'; exit 1; }
mkdir -p "$HOME/Applications"
if [[ -e "$dest" || -L "$dest" ]]; then
  check "$dest" && diff -qr "$src" "$dest" >/dev/null || {
    echo '已有不同版本，已保留。請先退出舊版，再移到備份資料夾。'; exit 1
  }
else
  stage=$(mktemp -d "$HOME/Applications/.saythru-lite.XXXXXX")
  trap '/bin/rm -rf "$stage"' EXIT
  ditto "$src" "$stage/ready.app"
  check "$stage/ready.app"
  /usr/bin/osascript -l JavaScript - "$stage/ready.app" "$dest" <<'JS'
ObjC.bindFunction('renamex_np', ['int', ['char *', 'char *', 'unsigned int']])
function run(args) {
    if ($.renamex_np(args[0],args[1],4)!==0) throw Error('無法安全安裝，已保留原檔。')
}
JS
fi
check "$dest"
echo "SayThru Lite · 長按左 Option，見到錄音中再講，放手出字。"
if [[ ${SAYTHRU_TEST_NO_LAUNCH:-0} != 1 ]]; then /usr/bin/open "$dest"; fi
