import SwiftUI

typealias JSON = [String: Any]
let sharedBundle = "io.github.aninstein.dex-computer-use"
let appDisplayName =
  Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Dex"

let lime = Color(red: 0.19, green: 0.40, blue: 0.92)
let page = Color(nsColor: .textBackgroundColor)
let rail = Color(
  nsColor: NSColor(name: nil) { a in
    a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(white: 0.15, alpha: 1) : NSColor(srgbRed: 0.965, green: 0.97, blue: 0.98, alpha: 1)
  })
let faded = Color.secondary
let rule = Color.primary.opacity(0.10)

struct Job: Identifiable, Decodable {
  let id, goal, model, kind, mode, until: String
  var state, result: String
  let pid: Int32?
  let answer, traceId, retryOf, composer, recovering: String?
  let effects: [TaskEffect]?
  let sourceAgent, continuationOf: String?
  let duplex: Bool?
  let trace: [TraceEvent]?
  let started, ended, claimUntil: Double?

  let limit, completed: Int
  let created: Double
  var active: Bool { state == "queued" || state == "running" }

  var label: String {
    if state == "queued", (claimUntil ?? 0) > Date.now.timeIntervalSince1970 { return "宿主已领取" }
    return ["running": "进行中", "done": "已完成", "queued": "待宿主读取", "cancelled": "已取消", "review": "需核对"][state]
      ?? state
  }
  var detail: String { result }
}
struct TraceEvent: Decodable, Identifiable {
  struct Timing: Decodable {
    let firstPostMs, lastUpMs, observeStartMs, nativeMs: Int?
  }
  let actor, decision, commandID, dispatch, release, outcome: String?
  let timing: Timing?
  let receipt: TaskEffect?
  let seq, step: Int
  let title, phase, detail: String
  let at: Double
  let end: Double?
  var id: Int { seq }
  var tint: Color {
    switch phase {
    case "act", "start": return .cyan
    case "plan": return Color(red: 0.74, green: 0.65, blue: 1)
    case "verify", "done": return lime
    case "repair", "interrupted", "review": return .orange
    default: return faded
    }
  }
}

let sharedDefaults = UserDefaults.standard
func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
  var value: CFTypeRef?
  AXUIElementCopyAttributeValue(node, name as CFString, &value)
  return value
}

func axElement(_ node: AXUIElement, _ name: String) -> AXUIElement? {
  guard let v = attribute(node, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
  return (v as! AXUIElement)
}

func secureInput(_ pid: pid_t) -> Bool {
  let app = AXUIElementCreateApplication(pid)
  guard let focus = axElement(app, kAXFocusedUIElementAttribute) else { return false }
  return ElementContext.isSecure(
    role: attribute(focus, kAXRoleAttribute) as? String ?? "",
    subrole: attribute(focus, kAXSubroleAttribute) as? String ?? "")
}
final class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
