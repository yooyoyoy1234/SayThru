# SayThru Lite · macOS

[下載 0.3.1 試用版](https://github.com/yooyoyoy1234/codex-ime-dictation/releases/download/saythru-lite-v0.3.1/SayThru-Lite-0.3.1-Mac.zip) · [Antigravity 安裝指引](Antigravity.md) · [發佈說明及檔案核對](https://github.com/yooyoyoy1234/codex-ime-dictation/releases/tag/saythru-lite-v0.3.1)

長按左 Option 講廣東話，放手將原文寫入草稿。右 Option 留畀 Codex 原生聽寫。完整版嘅語音翻譯同畫面快捷鍵保持原樣。詳情見[使用說明](使用說明.txt)。

Lite 係獨立嘅選單列程式。可選嘅 saythru-lite 指引供 Agent 做安裝同排查。歷史版純聽寫設定工具繼續封存。

## 長句聽寫

macOS 26 或以上裝有相應模型時，0.3 版會使用本機連續辨識，保留停頓前後已完成嘅片段，最長五分鐘。其餘系統或語言沿用一分鐘上限。最後 15 秒顯示倒數。辨識出錯先自動重試，亦可以喺咪高峰選單揀「重新辨識上一段並貼上」。原本有半句就先刪除或者揀另一個空白輸入框，避免重複。只限本機長句模式。聲音只暫存喺記憶體，最多五分鐘，下一次錄音、手動清除、休眠或退出就會清走。

## 放手即貼

0.3.1 會喺文字框未出現時要求前台程式提供輔助介面，並等待原視窗回報輸入位置。等候期間轉 App、點擊或打字都會中止自動寫入。無法確認輸入位置時，如果仍在原本 App，未開啟安全輸入，同埋剪貼簿由開始收音至今未變，Lite 會先留本機副本，顯示「已複製」後可按 ⌘V。

收音前記住目前視窗同輸入位置，放手後再核對焦點、游標同選取狀態。確認位置安全就自動複製到本機剪貼簿，並且只寫入一次。優先執行 App 嘅「貼上」選單，冇提供先根據文字框能力用原生插入或 ⌘V。唔會送出 Enter，亦唔需要揀操作。冇為個別聊天 App 寫規則。

部分網頁無法讀回文字，即使確認唔到都唔會自動重貼。轉咗視窗、焦點不明或者有選取文字時會停止寫入。上一句會喺 Lite 記憶體保留五分鐘。如果真係冇出字，點入文字框，喺咪高峰選單揀「貼上上一句」。剪貼簿嘅副本會取代舊內容，唔會跟住五分鐘計時清除。

## 開發同測試

喺 repo 根目錄，用有 Swift 編譯器嘅 Mac 執行。本版用到嘅收音、寫入同快捷鍵原始碼已固定喺 `lite/Shared`，可以單獨編譯。只需安裝 Lite App 就可以使用。

```zsh
set -eu
d=$(mktemp -d)
s=lite/Shared
zsh lite/build.zsh "$d/SayThru Lite.app"
swiftc -swift-version 5 "$s"/{RightHandShortcut,SystemHotKeys}.swift lite/Sources/Policy.swift lite/Tests/Behaviour.swift -o "$d/behaviour"
"$d/behaviour"
```

另外可執行以下測試，會短暫開啟一個測試視窗。執行測試嘅程式需要輔助使用授權。只用固定文字，唔需要開咪。測試會用測試文字取代剪貼簿內容。請喺測試期間保持測試視窗為焦點。

```zsh
app="$d/TestEditor.app"
mkdir -p "$app/Contents/MacOS"
swiftc -parse-as-library -swift-version 5 lite/Tests/Editor.swift -o "$app/Contents/MacOS/TestEditor"
sed 's/app.saythru.lite/app.saythru.fixture/;s/SayThruLite/TestEditor/;s/SayThru Lite/SayThru Fixture/g' lite/Info.plist > "$app/Contents/Info.plist"
codesign --force -s - --timestamp=none "$app"
swiftc -swift-version 5 -D SAYTHRU_LITE "$s/DraftDestination.swift" lite/Tests/Insertion.swift -o "$d/test"
folder=$(mktemp -d)
"$app/Contents/MacOS/TestEditor" "$folder" &
pid=$!
sleep 1
"$d/test" "$folder" "$pid"
wait "$pid"
```

## 更新後快捷鍵冇反應

喺有 Swift 命令列工具嘅 Mac，雙擊 `Check-Lite.command` 檢查 `~/Applications/SayThru Lite.app`。工具只核對程式同快捷鍵監聽狀態，唔讀取按鍵內容，亦唔測試咪高峰或貼字。已啟動監聽就直接結束，未開程式就開返。如果程式運行中但冇監聽，會先問你想唔想重開一次。重開會清除暫存。只想檢查，可以執行 `./lite/Check-Lite.command --check-only`。

本機臨時簽署嘅版本重新編譯後，macOS 可能要求重新授權。平時保留已驗證嘅 App，同一個版本直接使用原本嘅安裝包。重開後如果仍然未能監聽，按咪高峰選單顯示嘅項目處理，毋須清除其他 App 嘅授權。
