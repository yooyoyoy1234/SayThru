---
name: saythru-lite
description: Set up and troubleshoot SayThru Lite on macOS for left Option speech-to-draft, missing text and retrying an unsent dictation. Native Codex right Option and the full translator have separate settings.
---

# SayThru Lite

- Lite 負責左 Option 聽寫。右 Option 留畀 Codex 原生功能。右 Command 加右 Option 由完整版翻譯。用戶可自行改掣，排查前先核對實際用緊邊個。
- 安裝要用完整 Mac Lite ZIP 嘅 Install.command。只裝呢份指引唔會提供錄音。已安裝時打開 ~/Applications/SayThru Lite.app。唔需要重設輸入法、Codex 或完整版，亦毋須登記 MCP。
- 檢查麥克風、語音辨識、輔助使用、輸入監察係咪批畀 SayThru Lite 本身，預設講廣東話。按住左 Option 約 0.3 秒見到錄音中先講，放手出草稿。
- 0.3 放手會自動複製到本機剪貼簿，再喺原位寫入一次。唔彈操作選單，唔會按 Enter。包括原生文字框，優先用 App 嘅「貼上」指令。選單顯示上次輸入方法。無法讀回唔代表失敗，唔好自動再貼。剪貼簿舊內容會被取代。五分鐘限期只適用於 Lite 嘅記憶體。
- 已裝相應本機模型嘅 macOS 26 或以上可連續錄五分鐘，其他情況一分鐘，最後 15 秒倒數。辨識失敗或只得半句，先點入空白位置，五分鐘內揀「重新辨識上一段並貼上」。只限本機長句模式。覆核文字之前唔好另開新錄音。聲音暫存喺記憶體，下一次收音、清除、休眠或退出會刪走。唔儲存錄音檔。
- 如果有辨認結果但草稿確實冇字，五分鐘內點入正確文字框，喺 Lite 咪高峰選單揀「貼上上一句」。Lite 取唔到 Codex 之前錄嘅句子。
- 實測只用空白草稿同固定例句，唔傳送。分開報告實體按鍵及收音、辨認、寫入同最後見到嘅草稿。
- 0.3.1 如果轉 App 後顯示「已複製」，先確認原來草稿冇出字，再用 ⌘V。若顯示「上一句已保留」，唔代表剪貼簿有副本，先用「貼上上一句」。唔好重開或者錄下一段，避免清除暫存。
- 「請點入文字框」可能係前台程式未回報焦點。先確認正確文字框、有游標、冇選取或組字；用空白草稿測試切換視窗後再開始聽寫。0.3.1 會喺開始聽寫時要求前台程式回報輔助介面，唔會喺錄音途中跟去另一個視窗貼字。檢查工具只驗證快捷鍵，唔證明聽寫同貼字都成功。
