# SayThru

**[下載 SayThru 0.5.5 · Mac 整合試用版](https://github.com/yooyoyoy1234/SayThru/releases/download/saythru-v0.5.5/SayThru-0.5.5-Mac.zip)** · [安裝及快捷鍵](combined/README.md) · [發佈說明及檔案核對](https://github.com/yooyoyoy1234/SayThru/releases/tag/saythru-v0.5.5)

一個選單列程式，可以聽寫、輸入翻譯草稿、圈選畫面翻譯同處理語音訊息。圈選範圍只有桌面時，偵測到似檔名嘅文字會顯示「已略過桌面檔名」。原本檔名同資料夾名會保留。

**0.5.5 起，Mac 整合版沿用固定公開簽署身份。** 由舊版升級可能要重新授權。日後沿用權限仍視乎 macOS 嘅判斷。公開版未經 Apple 公證，macOS 可能阻止開啟。毋須安裝或信任額外憑證。

0.5.4 加入「原位補貼」，並改善微信首次貼上。每句只自動嘗試一次。見到「草稿已保留」時，請先確定輸入框冇出字再補貼。微信流程只喺模擬輸入框測試過。

退出舊版，解壓後將 `SayThru.app` 放到「應用程式」再打開。適用於 macOS 13 或以上，採用固定自簽。請勿同時執行 Lite、舊版 Relay 同整合版。

[Codex 右 Option 快捷鍵設定工具（選用）](https://github.com/yooyoyoy1234/SayThru/releases/download/saythru-v0.5.5/SayThru-0.5.5-Codex-Shortcut-Skill.zip) · [使用條件](combined/README.md#codex-右-option)

**[下載 SayThru Lite 0.3.1 · Mac 試用版](https://github.com/yooyoyoy1234/SayThru/releases/download/saythru-lite-v0.3.1/SayThru-Lite-0.3.1-Mac.zip)** · [交畀 Antigravity 安裝](lite/Antigravity.md) · [使用說明](lite/README.md)

只想聽寫可以用 Lite。點入文字框，撳住左 Option 講廣東話，放手出草稿。可以改用右 Command。支援 macOS 13 或以上，未經 Apple 公證。

> **Mac 速成聽寫仍可能錄到音但冇字 · 2026-12-15 更正**
> 我哋曾經喺 Mac 桌面版 `26.1209.22210` 用速成成功出字。其後喺 `26.1212.21740` 收到回報，用原生右 Option 聽寫，速成錄到音但草稿冇字，轉用 ABC 就正常。未確認原因，亦未逐一測試其他輸入法。
>
> **Mac dictation with Quick Cangjie can still leave the draft empty.** A test on `26.1209.22210` succeeded. On `26.1212.21740`, a user reported that native dictation recorded Cantonese but inserted text only after switching to ABC. The cause is unconfirmed. The [shortcut-only Skill remains archived](dictation-only/README.md).

## 用速成講廣東話

1. **試原生聽寫。** 如果已將長按聽寫設為右 Option，保持速成，點入空白草稿，撳住右 Option 講一句再放手。要睇草稿有冇字，單靠錄音提示未能確認成功。
2. **有錄音但冇字。** 喺同一個文字框轉用 ABC 再試一次。如果只係 ABC 出到字，可以暫時用 ABC，或者用下面嘅獨立聽寫功能。
3. **想保持速成。** 可以用上面嘅 Lite。如果已經用緊 Mac 完整版 Beta 16，喺選單列波形揀「自訂快捷鍵…」，為預設關閉嘅原文聽寫設定一組冇衝突嘅掣，例如左 Option。儲存後點入文字框，撳住講、放手檢查草稿。呢個功能用 Apple 語音辨識。

[舊純聽寫 Skill](dictation-only/README.md) 已於 2026-12-12 停止維護。佢只設定快捷鍵，無法修復錄音後冇字嘅問題。

## 聽寫及翻譯工具 · Downloads

| Choose a download | What you get |
| --- | --- |
| [SayThru 0.5.5 · Mac Preview](https://github.com/yooyoyoy1234/SayThru/releases/download/saythru-v0.5.5/SayThru-0.5.5-Mac.zip) | Dictation, translated drafts, live screen translation and voice messages in one menu bar app. Quit older versions first. Drag SayThru.app to Applications. Self-signed with a stable public release identity since 0.5.5. Not notarized. macOS may block launch or request permissions again. |
| [SayThru Lite 0.3.1 · Mac Preview](https://github.com/yooyoyoy1234/SayThru/releases/download/saythru-lite-v0.3.1/SayThru-Lite-0.3.1-Mac.zip) | Standalone dictation for macOS 13+. Hold left Option to speak and release to insert a draft. Configurable shortcut, no Codex account required. Locally signed, not notarized. |
| [聽寫＋翻譯 · Mac Beta 16 Preview](https://github.com/yooyoyoy1234/SayThru/releases/download/desktop-beta-16/Codex-IME-Dictation-Beta-16-Preview-Mac.zip) | Mac menu bar app for dictation, translated drafts, live screen translation, WhatsApp voice messages and optional Agent Connect setup. |
| [Windows x64 · Experimental](https://github.com/yooyoyoy1234/SayThru/releases/download/desktop-beta-1/Screen-Translate-Windows-x64-beta.1.zip) | Standalone live screen translation and voice drafts. Bundled offline models, approximately 1.17 GB. |


[Beta 16 發佈說明及 SHA-256](https://github.com/yooyoyoy1234/SayThru/releases/tag/desktop-beta-16) · [快速使用說明](full/由此開始%20-%20快速使用說明.txt)

## 獨立完整版 · Beta 16

**Mac 6.2 Beta 16 Preview** 加入 [Agent Connect](full/Agent%20Connect.md)，亦修正咗廣東話問路時將「最近」誤譯做 *recently* 嘅問題。

1. **講嘢出翻譯草稿**　解壓 ZIP，雙擊「安裝.command」，揀好回覆語言。點入聊天框，撳住右 Command＋右 Option 講嘢，放手後檢查譯文，再自行傳送。用快捷鍵毋須連接 Agent。
2. **叫 Agent 主動翻譯**　雙擊「連接 Agent.command」，揀你用緊嘅客戶端。提供 Grok CLI、Gemini CLI、Cursor、Claude Desktop、VS Code 同 Codex CLI 六款設定範本，亦可以複製通用 MCP 設定。建議用 Python 3.11 或以上。

我哋用廣東話測試錄音，保持「速成」，喺 Grok Bot、Muse 同 Cursor 嘅聊天框驗證咗原文同英文譯文寫入。測試未涵蓋實體快捷鍵同咪高峰收音。其他 App 嘅支援視乎輸入框實作。

安裝同升級都唔會轉輸入法或改 Codex 快捷鍵。喺選單列波形可以自訂快捷鍵、檢查權限同複製上次結果。詳見[使用說明](full/使用說明.txt)及[開發路線](full/ROADMAP.md)。

**Mac 6.2 Beta 16 Preview** adds optional [Agent Connect setup](full/Agent%20Connect.md) and improves English translations of Cantonese directions. Install with **Install.command**. Hold right Command + right Option in a text field to dictate a translated draft. No MCP setup is needed for keyboard shortcuts. We verified draft insertion in Grok Bot, Muse and Cursor with prerecorded Cantonese speech. Live microphone capture and physical shortcuts still need testing in each app.

可以喺 WhatsApp 語音泡泡下面睇譯文，唔使播錄音。喺選單列波形開啟「自動翻譯新收到嘅 WhatsApp 語音」，打開對話，見到新收到嘅語音就會自動翻譯。舊語音可以移滑鼠上去撳「譯」。譯過嘅語音會喺你部 Mac 按對話分夾儲存。第一次取得音檔時，WhatsApp 儲存選單可能會短暫出現。

如需啟用可選嘅本機多語言辨識。裝好 Homebrew 後，喺解壓資料夾執行下面指令，一次下載約 574 MB 嘅 Whisper 模型。將「對方講」設為「自動（本機辨識）」，收到西班牙文、法文、日文等語音時，就可以沿用「我想睇」嘅語言出譯文。本機翻譯需要相應語言組合。

```sh
zsh codex-ime-dictation/scripts/install-voice-languages.zsh
```

如果助手未能辨認目前對話，語音泡泡可能顯示「再試」。請保持該對話開啟，再按一次。

[第一次安裝同試用](full/由此開始%20-%20快速使用說明.txt) · [English setup and WhatsApp guide](full/Read%20Me.txt)

如果升級後完整版助手嘅快捷鍵冇反應，請喺 macOS「私隱與保安」重新准許 Codex Dictation Relay 使用輔助使用同輸入監察，再重開助手。

用選單列波形分開揀畫面同回覆語言。左 **Control＋左 Option** 圈選或停止畫面翻譯。喺文字框按住右 **Command＋右 Option** 講嘢，放手輸入翻譯草稿。普通本機翻譯需要 macOS 26 或以上，同已安裝嘅相應語言包。其他選擇及使用 Codex 帳戶補譯時會分享嘅資料，見[完整說明](full/使用說明.txt)。

The companion app is ad-hoc signed for beta testing. macOS can ask you to approve screen capture or other permissions again after an update. The [English guide](full/Read%20Me.txt) explains the shortcuts and language controls. To build the companion app locally with a compatible Swift SDK, run `zsh full/codex-ime-dictation/scripts/build-relay.zsh` from the repository root.

SayThru is an independent community project. Lite works without a Codex account.

## Windows x64 測試版

適用於 Windows 10 2004 或更新版本嘅 x64 電腦。解壓整個 Windows ZIP，雙擊 **Install.cmd**。首次設定按 Windows 顯示語言預選閱讀同回覆語言。右 Ctrl＋右 Alt 圈選畫面，喺輸入框按住右 Win＋右 Alt 講翻譯草稿。Windows 版用自己嘅本機模型。見[Windows 使用說明](windows/使用說明.txt)。

The Windows OCR and translation engines have been exercised on test images using the bundled models on a Mac. Windows installation, global shortcuts, microphone capture and draft insertion still need testing on a Windows PC. [Report your result](https://github.com/yooyoyoy1234/SayThru/issues) with your Windows version, keyboard layout, app and which step worked or failed.

Licensed under the [MIT License](LICENSE). Copyright (c) 2026 Choi Kwok Yin.
