import Foundation

// One atomic file per run. Host instructions remain local until a skill explicitly reads them.
struct Journal {
  static var directory: URL {
    Preferences.location.deletingLastPathComponent().appendingPathComponent("tasks")
  }
  static func path(_ id: String) -> URL { directory.appendingPathComponent(id + ".json") }
  static func list() -> [Job] {
    let files =
      (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
      ?? []
    return files.filter { $0.pathExtension == "json" }.compactMap { file -> Job? in
      guard let record = try? JSONDecoder().decode(Job.self, from: Data(contentsOf: file)),
        UUID(uuidString: record.id) != nil,
        file.lastPathComponent == record.id + ".json"
      else { return nil }
      if record.state == "running", let pid = record.pid, kill(pid, 0) != 0 && errno == ESRCH {
        var stale = record
        stale.state = "review"
        stale.result = "讲解进程已退出，未确认完成"
        return stale
      }
      return record
    }.sorted { $0.created < $1.created }
  }
  @discardableResult static func queue(_ text: String) throws -> String {
    guard !text.isEmpty, text.count <= 4000 else { throw Failure("指令限 4000 字") }
    var run = Journal(goal: text, mode: "inbox", limit: 1)
    try run.update("等待宿主读取，尚未执行", step: 0, state: "queued")
    return run.id
  }

  static func inbox() -> [JSON] {
    list().filter { $0.state == "queued" }.map { job in
      ["id": job.id, "text": job.goal, "mode": job.mode,
       "claimed": (job.claimUntil ?? 0) > Date.now.timeIntervalSince1970]
    }
  }

  // All writers are serialized on the resident application's main actor.
  private static func pending(_ id: String) throws -> JSON {
    guard UUID(uuidString: id) != nil,
          let item = try JSONSerialization.jsonObject(with: Data(contentsOf: path(id))) as? JSON,
          item["state"] as? String == "queued", item["id"] as? String == id
    else { throw Failure("没有待处理的指令") }
    return item
  }
  static func claim(_ id: String) throws -> JSON {
    var item = try pending(id)
    guard item["mode"] as? String == "inbox" else { throw Failure("示教请使用 learn 和 remember") }
    guard (item["claimUntil"] as? Double ?? 0) <= Date.now.timeIntervalSince1970
    else { throw Failure("任务已被其他宿主领取") }
    let token = UUID().uuidString
    let until = Date.now.timeIntervalSince1970 + 1800
    item["claimToken"] = token
    item["claimUntil"] = until
    try JSONSerialization.data(withJSONObject: item).write(to: path(id), options: .atomic)
    return ["id": id, "token": token, "claimUntil": until]
  }
  static func release(_ id: String, _ token: String) throws {
    var item = try pending(id)
    guard item["claimToken"] as? String == token else { throw Failure("领取凭据不匹配") }
    item.removeValue(forKey: "claimToken")
    item.removeValue(forKey: "claimUntil")
    try JSONSerialization.data(withJSONObject: item).write(to: path(id), options: .atomic)
  }
  static func complete(
    _ id: String, _ result: String, cancelled: Bool = false, lesson: String? = nil, token: String? = nil
  ) throws {
    var item = try pending(id)
    if !cancelled && item["claimToken"] as? String != token { throw Failure("领取凭据不匹配") }
    if !cancelled, token != nil, (item["claimUntil"] as? Double ?? 0) <= Date.now.timeIntervalSince1970 {
      throw Failure("领取已过期，请重新核对任务状态")
    }
    item.removeValue(forKey: "claimToken")
    item.removeValue(forKey: "claimUntil")
    if !cancelled, item["mode"] as? String == "teach" {
      guard let lesson, lesson.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil else {
        throw Failure("请使用 dex remember 保存示教技能")
      }
      let folder = Preferences.location.deletingLastPathComponent().appendingPathComponent(
        "learned"
      ).appendingPathComponent(lesson)
      guard
        let recipe = try JSONSerialization.jsonObject(
          with: Data(contentsOf: folder.appendingPathComponent("recipe.json"))) as? JSON,
        recipe["lesson"] as? String == id,
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("SKILL.md").path)
      else { throw Failure("找不到对应技能") }
    }
    item["state"] = cancelled ? "cancelled" : "done"
    guard !result.isEmpty, result.count <= 4000 else { throw Failure("请填写 1 至 4000 字的宿主结果") }
    item["result"] = result
    item["completed"] = cancelled ? 0 : 1
    var trace = item["trace"] as? [JSON] ?? []
    trace.append([
      "seq": trace.count, "step": 1, "title": result, "detail": "",
      "phase": cancelled ? "cancelled" : "done", "at": Date.now.timeIntervalSince1970 * 1000,
      "actor": cancelled ? "user" : "ai",
    ])
    item["trace"] = trace
    item["ended"] = Date.now.timeIntervalSince1970 * 1000
    try JSONSerialization.data(withJSONObject: item).write(to: path(id), options: .atomic)
  }
  static func control(_ id: String, _ value: String) {
    guard UUID(uuidString: id) != nil else { return }
    try? Data(value.utf8).write(
      to: directory.appendingPathComponent(id + ".control"), options: .atomic)
  }
  let goal: String
  let mode: String
  let limit: Int
  let id = UUID().uuidString
  private let created = Date.now.timeIntervalSince1970 * 1000
  private var trace = [JSON]()
  init(goal: String, mode: String, limit: Int) {
    self.goal = goal
    self.mode = mode
    self.limit = limit
  }
  var signal: String {
    (try? String(
      contentsOf: Self.directory.appendingPathComponent(id + ".control"), encoding: .utf8)) ?? ""
  }
  mutating func update(_ text: String, step: Int, state: String = "running") throws {
    let now = Date.now.timeIntervalSince1970 * 1000
    let ended = state != "queued" && state != "running"
    trace.append([
      "seq": trace.count, "step": step, "title": text, "detail": "", "phase": ended ? state : "act",
      "at": now, "actor": mode == "inbox" ? "user" : "executor",
    ])
    var item: JSON = [
      "pid": getpid(), "id": id, "goal": goal, "mode": mode, "kind": mode, "model": "Dex",
      "until": "", "state": state,
      "limit": limit, "completed": step, "result": text, "created": created, "trace": trace,
      "sourceAgent": mode == "teach" ? "手把手示教" : mode == "inbox" ? "桌面浮窗" : "Dex",
    ]
    if ended {
      item["ended"] = now
      try? FileManager.default.removeItem(
        at: Self.directory.appendingPathComponent(id + ".control"))
    }
    try FileManager.default.createDirectory(
      at: Self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try JSONSerialization.data(withJSONObject: item).write(to: Self.path(id), options: .atomic)
  }
}
