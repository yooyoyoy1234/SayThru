# SayThru 0.5.5 Preview Mac 整合試用版（40）

## 公開版簽署 · Public release signing

由 0.5.5 開始，Mac 整合版使用固定自簽憑證。由 0.5.4 或更早版本升級時，可能需要重新授權。新身份旨在減少日後更新重複授權，未喺另一部 Mac 驗證權限沿用。macOS 可能阻止開啟。唔需要安裝憑證、改信任設定或關閉系統保護。已有個人固定簽署版嘅用戶，請沿用原有製作方式。

The first transition may require fresh permissions. Retention across updates on other Macs is unverified. macOS may block this preview. Do not install a certificate or disable security protections. Keep using your own signing process if you maintain a separate personal build.

- 公開憑證名稱 / Certificate name　`SayThru Public Releases 01`
- 公開憑證指紋 / Certificate SHA-256　`1b469a29df60bcee545113621e9f5fb95a544d4a98109d63091ba1738baf6f14`

## 跨程式聽寫

微信只提供輸入區域時，若焦點仍然相同、已開啟保留剪貼簿副本，而且微信「貼上」可用，放手後可直接用該指令一次。聽寫時手動撳「原位補貼」之後，即使讀唔返結果，今次開啟期間下一句亦會優先沿用該程式嘅補貼方法。每句重新核對位置。

點入想輸入嘅位置，按住右 Command 講，放手後檢查草稿。若改過聽寫快捷鍵就用返自己嗰粒。右 Option 仍然由 Codex 處理，SayThru 只可以補貼自己收到嘅草稿。

- 只會自動嘗試輸入一次。未能核對時，先睇有冇出字。冇字先撳「原位補貼」。浮窗唔會搶走游標，亦可以直接撳「複製」。
- 原位補貼會核對原本嘅程式、視窗同輸入位置。換咗位置可以用選單嘅「貼上上次聽寫」，主動指定而家嘅輸入框，或者自行複製貼上。聽寫草稿最多保留五分鐘，開始新錄音會清除舊一句。
- 若程式冇公開輸入框資料，原位補貼只可以用佢已啟用嘅「貼上」指令。若連貼上都唔支援，請先複製。密碼欄、組字中或已有選取文字時會拒絕輸入。
- 成功核對或經手動原位補貼嘅聽寫輸入方式會按程式暫存在記憶體，退出 SayThru 後清除。

**WeChat preview.** When the original input area stays focused and clipboard copies are enabled, SayThru can use WeChat’s enabled Paste command once. Check the field before retrying. The test used a simulated editor. Behaviour in live WeChat chats is unverified.

## 安裝或更新

1. [下載 Mac 整合版](https://github.com/yooyoyoy1234/SayThru/releases/download/saythru-v0.5.5/SayThru-0.5.5-Mac.zip)。需要 macOS 13 或以上。支援 Apple Silicon，同時提供 Intel 程式碼，未喺 Intel 實機測試。固定自簽，未經 Apple 公證。
2. 備份現有程式同設定，退出舊版 SayThru、Lite 或 Codex Dictation Relay。解壓後將 `SayThru.app` 放入「應用程式」。升級時沿用原來安裝位置，避免開兩份。毋須執行舊版安裝指令。
3. 打開程式，喺選單列揀波形圖示。若更新後快捷鍵冇反應，先喺「系統設定 → 私隱與保安」核對「輸入監察」及「輔助使用」，再按系統提示重開。
4. 整合版嘅新版本請到 [GitHub 發佈頁](https://github.com/yooyoyoy1234/SayThru/releases) 手動下載。程式內置嘅舊版更新檢查未支援整合版。

**Mac installation.** Quit earlier versions, back up the app and settings, then drag `SayThru.app` to Applications. Open it from there and check the waveform menu. The preview uses a stable self-signed release certificate and has not been notarized by Apple. Updates may require fresh permission grants. Download updates manually from GitHub.

## 快捷鍵同權限

沿用完整版設定及語音檔位置。首次開啟可以先揀功能。聽寫同語音翻譯需要咪高峰、語音辨識、輔助使用同輸入監察。畫面翻譯喺擷取時先要求螢幕錄製，冇輸入監察仍可以用選單圈選。讀語音檔用語音辨識，揀 WhatsApp 訊息另需輔助使用。更換本機簽署嘅版本後可能要重新批准。選單內可更改設定。

| 操作 | 用途 |
|---|---|
| 喺 Codex 長按右 Option | 原生聽寫。開啟「Codex 右 Option · 自動切換輸入法」後會暫借 ABC 或 US，等貼上後還原。要 macOS 14.2 或以上，並已將原生長按鍵設定為右 Option。 |
| 長按右 Command | 獨立聽寫。沿用舊偏好，可喺「語音輸入」改語言、重新辨識或清除上一段。主選單可以補貼上一句、暫停聽寫同自訂快捷鍵。 |
| 同時長按右 Command ＋ 右 Option | 翻譯語音到草稿，唔會自動傳送。 |
| 左 Control ＋ 左 Option | 圈選或停止畫面翻譯。 |
| 波形選單 | 設定閱讀及回覆語言、語境修正、個別程式偏好、WhatsApp 語音翻譯及語音檔。 |

圈選持續畫面翻譯時，桌面檔名同資料夾名會保留原文。如果範圍內只有桌面，偵測到似檔名嘅文字時會短暫顯示「已略過桌面檔名」。每次圈選最多一次，提示消失後持續翻譯仍然開住。圈選範圍同時有程式視窗時，會繼續處理視窗入面嘅文字。

## Codex 右 Option

獨立聽寫同翻譯毋須另裝快捷鍵工具。想喺 Codex 用原生聽寫，可以先喺 Codex 將長按鍵設為右 Option。另附嘅 `codex-dictation-shortcut` 只供檢查同設定呢粒掣。喺解壓後嘅工具資料夾執行 `zsh scripts/setup.zsh check` 可以先核對現有設定。請勿喺冇指定操作嘅情況下執行腳本。

若手動轉咗輸入法，助手會尊重新選擇。切走視窗會延後還原。遇到敏感輸入框、未完成選字或快捷鍵衝突時，助手可能唔會切換。右 Option 嘅錄音及草稿由 Codex 本身處理。切換功能只適用於 Codex。

還原時退出整合版，移開 SayThru.app，將備份嘅舊版程式放返原位。若需撤銷另外安裝嘅快捷鍵，先檢查有冇修改紀錄，無修改就唔使 undo。

## 新用法

- 舊用家喺波形選單 → 設定 → 開始設定，可以重新進入引導。揀語音輸入，確認權限後試按住快捷鍵講一句，練習結果只出喺試講視窗。
- 語音輸入同語音翻譯可以分別設定講嘅語言。翻譯語言 → 揀我講、我想睇、我想用嚟覆及語氣 → 加入常用 → 儲存。之後喺主選單「常用語言組合」切換。個別程式偏好優先。切返普通翻譯時會關閉語境修正下隱藏嘅帳戶補譯選項。
- 搜尋到個語言，仍要睇呢部機支唔支援。可用狀態係指普通本機語音翻譯。繁簡書面語改寫可揀語氣，用「試譯一句」核對本機語境修正結果，試譯唔會用帳戶。
- 浮窗顯示收音強弱、時間同取消掣。未能核對出字時，先睇文字框，確認冇字先手動重試。補貼會重新檢查當前輸入位置。保留最近一次結果，唔建立永久聽寫歷史。
- 偵測到重複快捷鍵就保留可用項目，開「自訂快捷鍵」處理有衝突嘅組合。舊有快捷鍵偏好唔會自動覆寫。

## 文字處理

提示只檢查有冇視窗同文字，唔會查閱桌面檔案清單，亦唔會將被略過嘅檔名交去翻譯。牆紙或縮圖有字可能誤觸提示，太細嘅字亦有機會偵測唔到。預覽程式入面開啟嘅桌面截圖屬於視窗內容。

普通本機翻譯需要 macOS 26 或以上同已安裝嘅相應語言組合。開啟 Codex 帳戶補譯前，請先確認你願意將待譯文字交畀該服務。聽寫可以改寫剪貼簿內容，貼上前請檢查現有草稿。

## 本機編譯

由專案根目錄執行

```zsh
SAYTHRU_COMBINED=1 zsh full/codex-ime-dictation/scripts/build-relay.zsh /tmp/SayThru.app
zsh combined/codex-dictation-shortcut/scripts/setup.zsh check
```

## 開發測試

喺專案根目錄執行。視窗測試會短暫顯示測試視窗，輸入測試需要已有輔助使用權限。語音測試只用合成錄音同已安裝嘅本機資源。

```zsh
zsh combined/tests/ExperienceCheck.zsh
zsh combined/tests/WeChatFirst.zsh
zsh combined/tests/GenericInput.zsh
zsh combined/tests/GenericInput.zsh --panel
zsh full/tests/DirectDelivery.zsh
zsh full/tests/DirectDelivery.zsh --speech
zsh full/tests/LongHold.zsh --live
```

## 維護者發佈 · Maintainer release

一般下載者毋須執行。下列流程只限維護者喺私人暫存目錄，從已核對嘅原始碼建立新版本。唔好重新簽署下載檔。先確認發佈用鑰匙圈身份同本機公開憑證仍然可用。缺失時停止，唔好上載中間版本。發佈前核對上一版公開簽署同新版本互認。

Run from the repository root on the release Mac. Only package the final SayThru.app after the signing step succeeds. For a local version check without starting dictation, run the executable with `--saythru-version`.

```zsh
set -eu
root="$PWD"
stage=$(mktemp -d)
unset RELAY_SIGN_IDENTITY
SAYTHRU_COMBINED=1 zsh full/codex-ime-dictation/scripts/build-relay.zsh "$stage/Intermediate.app"
(cd "$stage" && zsh "$root/combined/sign-public.zsh")
"$stage/SayThru.app/Contents/MacOS/DictationRelay" --saythru-version
```
