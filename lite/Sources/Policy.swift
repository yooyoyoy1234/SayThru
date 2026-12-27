import Foundation

enum LiteKey: String, CaseIterable {
  case leftOption, leftControl, rightCommand, f6, f7, f8, f9, f10
  var title: String {
    switch self {
    case .leftOption: return "左 ⌥ Option"
    case .leftControl: return "左 ⌃ Control"
    case .rightCommand: return "右 ⌘ Command"
    default: return rawValue.uppercased()
    }
  }
  var binding: RelayBindings {
    var b = RelayBindings(original: 0, speech: 0, screen: 0, external: 0)
    switch self {
    case .leftOption: b.original = RightHandShortcutState.leftOption
    case .leftControl: b.original = RightHandShortcutState.leftControl
    case .rightCommand: b.original = RightHandShortcutState.rightCommand
    default:
      if let k = SystemChord.choices.first(where: { $0.1 == title }) { b.mainKeys = [0: k.0] }
    }
    return b
  }
}

// No transcript, application name or routing choice is written to preferences.
struct LiteMemory {
  enum Route { case automatic, direct }
  struct Draft {
    let text: String
    let created: TimeInterval
    var lastApp: String?
    var lastRoute: Route?
  }
  private var draft: Draft?
  private var preferred: [String: Route] = [:]
  static let lifetime: TimeInterval = 300
  static func line(_ raw: String) -> String {
    raw.components(separatedBy: CharacterSet.controlCharacters.union(.newlines))
      .filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
  }
  mutating func store(_ raw: String, now: TimeInterval) {
    let text = Self.line(raw)
    draft = text.isEmpty ? nil : Draft(text: text, created: now)
  }
  mutating func clear() { draft = nil }
  mutating func current(_ now: TimeInterval) -> Draft? {
    if let d = draft, now < d.created || now - d.created >= Self.lifetime { clear() }
    return draft
  }
  func route(for app: String, retry: Bool) -> Route {
    if retry, let d = draft, d.lastApp == app, let last = d.lastRoute {
      return last == .direct ? .automatic : .direct
    }
    return preferred[app] ?? .automatic
  }
  mutating func record(_ app: String, direct: Bool, confirmed: Bool, inPlaceRetry: Bool = false) {
    let route: Route = direct ? .direct : .automatic
    draft?.lastApp = app
    draft?.lastRoute = route
    // A deliberate retry selects a method even in editors that cannot
    // report their text. It does not confirm insertion or authorize a second write.
    if confirmed || inPlaceRetry { preferred[app] = route }
  }
}
