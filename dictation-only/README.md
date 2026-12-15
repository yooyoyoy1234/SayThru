# 純聽寫 Skill 歷史檔案 · Dictation-only Skill archive

**2026-12-12 起停止開發及維護。** 呢個 Skill 只設定快捷鍵。舊版暫時切換輸入法嘅功能由當時嘅完整版助手負責。原始碼同舊安裝包保留作歷史參考。

## 速成聽寫測試紀錄

| 日期 | Mac 桌面版 | 原生右 Option 聽寫結果 |
| --- | --- | --- |
| 2026-12-12 | `26.1209.22210` | 助手已退出，沿用之前設定嘅右 Option。保持速成講廣東話，放手後 Codex 草稿有字，期間冇見到轉去 ABC。 |
| 2026-12-15 | `26.1212.21740` | 用戶回報速成錄到音，但放手後草稿冇字，轉用 ABC 就正常。 |

之前我哋將第一次測試成功寫成「已解決」，結論過早。兩次結果有差異，未能確認係咪版本更新造成，亦未驗證全新安裝或其他輸入法。想保持速成，可以參考[首頁嘅獨立聽寫設定](../README.md)。

## Quick Cangjie compatibility

The shortcut-only Skill was retired on 12 December 2026. It configured shortcuts. Earlier versions of the full companion handled input switching.

- **12 December · `26.1209.22210`** — With the companion closed and the existing right Option shortcut in place, Cantonese text appeared in the Codex draft while Quick Cangjie remained visibly selected.
- **15 December · `26.1212.21740`** — A user reported that native right Option dictation recorded audio with Quick Cangjie but left the draft empty. Switching to ABC allowed text insertion.

Our earlier claim that the issue was fixed was premature. These observations do not establish a version regression or cover clean installations and other input methods. The [Mac companion](../README.md) offers separate dictation through Apple speech recognition.

## 歷史下載 · Historical downloads

- [最後版本 · Right Option hold fix](https://github.com/yooyoyoy1234/codex-ime-dictation/releases/download/desktop-beta-13-hold-fix/Codex-Dictation-Only-Hold-Fix.zip)
- [初版 · Original release](https://github.com/yooyoyoy1234/codex-ime-dictation/releases/download/desktop-beta-1/Codex-Dictation-Only-macOS.zip)
- [原始碼 · Archived source](codex-dictation-shortcut/)
