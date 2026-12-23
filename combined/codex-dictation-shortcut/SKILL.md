---
name: codex-dictation-shortcut
description: Set up or repair Codex native right Option dictation on macOS for Cantonese, Quick Cangjie (速成), and other input methods when recording succeeds but no draft appears. Use with SayThru.
---

Run `/bin/zsh scripts/setup.zsh check` from this skill. Only run `apply` for an explicitly requested shortcut setup if the binding is missing. Preserve conflicting bindings and backups. Use `undo` only on request. Never edit the Codex app. Restart Codex only after a binding change and with the user's agreement.

For missing draft text, verify the integrated SayThru.app is running once, with microphone, speech recognition, Accessibility and Input Monitoring granted. Do not launch the old Lite or Relay alongside it. Check the menu item “Codex 右 Option · 自動切換輸入法”. The helper requires macOS 14.2 or later and an enabled ABC or US layout. This skill alone cannot switch input methods. Do not turn on any other global right Option shortcut.

Test in an empty Codex composer with 速成 selected. Hold right Option alone, speak, release and stay in that window. Expect one unsent draft and automatic restoration of the previous input method. Never inspect or send the draft. Manual input changes take priority. If the native route fails, use right Command for independent dictation with zh-HK selected. Use both right Command and right Option for translation, left Control and left Option for screen translation. Check actual customised shortcuts in the menu first.
