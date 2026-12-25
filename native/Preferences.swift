import Foundation
import Security

enum LiveModel: String, Codable, CaseIterable, Identifiable {
  case mini = "gpt-realtime-2.1-mini"
  case standard = "gpt-realtime-2.1"
  var id: String { rawValue }
  var title: String { self == .mini ? "GPT-Realtime-2.1 mini" : "GPT-Realtime-2.1" }
  var link: URL { URL(string: "https://developers.openai.com/api/docs/models/" + rawValue)! }
  var detail: String {
    self == .mini
      ? "快速查看单个控件、短提示和页面状态，优先考虑响应速度与成本。"
      : "核对包含多组字段、状态和编号的复杂页面，适合需要仔细辨认的画面。"
  }
}

enum Corner: String, Codable, CaseIterable, Identifiable {
  case auto, left, right
  var id: String { rawValue }
  var title: String {
    switch self {
    case .auto: "自动避让"
    case .left: "左上"
    case .right: "右上"
    }
  }
}

struct Preferences: Codable, Equatable {
  var grid = true
  var captions = true
  var trail = true
  var pointerScale = 1.0
  var notes = true
  var corner = Corner.auto
  var opacity = 0.97
  var model: LiveModel?

  static var location: URL {
    if let path = ProcessInfo.processInfo.environment["DEX_CONFIG_DIR"], path.hasPrefix("/") {
      return URL(fileURLWithPath: path).appendingPathComponent("settings.json")
    }
    return URL.applicationSupportDirectory.appendingPathComponent("DexComputerUse/settings.json")
  }
  func validate() throws {
    guard (0.75...1.75).contains(pointerScale), (0.5...1).contains(opacity) else {
      throw Failure("指针大小或悬浮框透明度超出范围")
    }
  }
  static func load(from file: URL = location) throws -> Preferences {
    if !FileManager.default.fileExists(atPath: file.path) { return Preferences() }
    let prefs = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: file))
    try prefs.validate()
    return prefs
  }
  func save(to file: URL = location) throws {
    try validate()
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(self).write(to: file, options: .atomic)
  }
}

// Credentials never enter the settings document, command line, timeline or skill output.
enum Credentials {
  private static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "dex-computer-use.page-recognition",
    kSecAttrAccount as String: "api.openai.com",
  ]
  static var environment: String? {
    let value = ProcessInfo.processInfo.environment["DEX_OPENAI_API_KEY"]?.trimmingCharacters(
      in: .whitespacesAndNewlines)
    return value?.isEmpty == false ? value : nil
  }
  static func read() throws -> String {
    if let key = environment { return key }
    var item: CFTypeRef?
    var q = query
    q[kSecReturnData as String] = true
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data,
      let key = String(data: data, encoding: .utf8), !key.isEmpty
    else { throw Failure("无法读取密钥，请在 Live 页面识别中设置 API Key") }
    return key
  }
  static func store(_ value: String) throws {
    let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty, !key.contains(where: { $0.isWhitespace }), environment == nil else {
      throw Failure("请检查密钥格式及环境变量")
    }
    let data = [kSecValueData as String: Data(key.utf8)]
    var result = SecItemUpdate(query as CFDictionary, data as CFDictionary)
    if result == errSecItemNotFound {
      result = SecItemAdd(query.merging(data) { _, b in b } as CFDictionary, nil)
    }
    guard result == errSecSuccess else { throw Failure("写入系统钥匙串失败") }
  }
  static func remove() throws {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure("移除密钥失败") }
  }
}
