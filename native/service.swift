import AppKit
import Darwin

// One request per local connection. The connection also owns the lifetime of queued work.
private final class Peer: @unchecked Sendable {
  let fd: Int32
  init(_ fd: Int32) { self.fd = fd }
  deinit { Darwin.close(fd) }

  var connected: Bool {
    var byte: UInt8 = 0
    let n = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
    return n < 0 && (errno == EAGAIN || errno == EINTR)
  }

  func request() throws -> [String] {
    var uid: uid_t = 0, gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { throw Failure("非当前用户") }
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while data.count < 65536 {
      let n = recv(fd, &chunk, chunk.count, 0)
      guard n > 0 else { break }
      data.append(contentsOf: chunk.prefix(n))
      if data.last == 10 {
        let request = try JSONSerialization.jsonObject(with: data) as? JSON
        guard request?["version"] as? Int == 1, let args = request?["args"] as? [String],
              !args.isEmpty, args.count <= 6, !args.contains(where: { $0.utf8.contains(0) })
        else { break }
        return args
      }
    }
    throw Failure("无效的 Dex 服务请求")
  }

  func send(_ response: JSON) {
    guard let data = try? JSONSerialization.data(withJSONObject: response) else { return }
    // Do not block AppKit on a slow client. Do not close until the write completes.
    DispatchQueue.global().async { [self] in
      var timeout = timeval(tv_sec: 5, tv_usec: 0)
      setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
      try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data + Data([10]))
    }
  }
}

@MainActor final class DexService {
  let state: Console
  private var listener: DispatchSourceRead?
  private var lock: Int32 = -1
  private var waiting = [UUID]()
  private var active: String?
  private var pendingTeach = false
  private var stopping = false
  private let home = Preferences.location.deletingLastPathComponent().appendingPathComponent("service")
  private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
  init(_ state: Console) { self.state = state }

  func listen() throws -> Bool {
    let fm = FileManager.default
    try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let info = try fm.attributesOfItem(atPath: home.path)
    guard info[.type] as? FileAttributeType == .typeDirectory, info[.ownerAccountID] as? UInt32 == getuid(),
          let mode = info[.posixPermissions] as? Int, mode & 0o077 == 0
    else { throw Failure("服务目录权限不正确") }
    let cwd = fm.currentDirectoryPath
    guard fm.changeCurrentDirectoryPath(home.path) else { throw Failure("无法进入服务目录") }
    defer { fm.changeCurrentDirectoryPath(cwd) }
    lock = open("server.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw Failure("无法打开服务锁") }
    if flock(lock, LOCK_EX | LOCK_NB) != 0 {
      if errno == EWOULDBLOCK { return false }
      throw Failure("无法锁定 Dex 服务")
    }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw Failure("无法打开本机套接字") }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: "dex.sock".utf8) }
    unlink("dex.sock")
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard bound == 0, chmod("dex.sock", 0o600) == 0, Darwin.listen(fd, 32) == 0
    else { Darwin.close(fd); throw Failure("Dex 本机服务无法监听") }
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "dex.accept"))
    source.setEventHandler { [weak self] in
      let client = accept(fd, nil, nil)
      guard client >= 0 else { return }
      _ = fcntl(client, F_SETFD, FD_CLOEXEC)
      var yes: Int32 = 1
      setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
      let peer = Peer(client)
      DispatchQueue.global().async { [weak self] in
        do {
          let args = try peer.request()
          Task { @MainActor in await self?.handle(args, peer) }
        } catch { peer.send(["error": error.localizedDescription]) }
      }
    }
    listener = source
    source.resume()
    return true
  }

  private var status: JSON {
    ["running": true, "protocol": 1, "pid": getpid(), "version": version, "floating": state.panel?.isVisible == true,
     "settings": state.window?.isVisible == true, "tab": state.tab.rawValue,
     "active": active ?? (state.teaching != nil || pendingTeach ? "teach" : state.boardActive ? "board" : ""),
     "waiting": waiting.count, "queued": Journal.list().filter { $0.state == "queued" }.count]
  }

  private func handle(_ args: [String], _ peer: Peer) async {
    do {
      let result = try await dispatch(args, peer)
      peer.send(["result": result])
    } catch { peer.send(["error": error.localizedDescription]) }
  }

  private func dispatch(_ args: [String], _ peer: Peer) async throws -> Any {
    guard peer.connected else { throw Failure("客户端已退出") }
    let op = args[0]
    guard !stopping else { throw Failure("Dex 服务正在退出") }
    switch op {
    case "status": return status
    case "stop":
      guard active == nil, waiting.isEmpty, !pendingTeach, state.canStopService
      else { throw Failure("Dex 有正在进行的任务或未保存的设置，请先完成") }
      stopping = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
      return ["stopping": true, "pid": getpid()]
    case "float": state.revealMini()
    case "settings" where args.count == 2:
      try await showSettings(args[1])
    case "config":
      return try JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences.load()))
    case "inbox": return Journal.inbox()
    case "enqueue" where args.count == 2:
      let id = try Journal.queue(args[1])
      state.refreshJobs()
      return ["id": id, "state": "queued"]
    case "claim" where args.count == 2: return try Journal.claim(args[1])
    case "release" where args.count == 3:
      try Journal.release(args[1], args[2])
    case "complete", "learned":
      guard (3...4).contains(args.count) else { throw Failure("缺少任务参数") }
      let lesson = op == "learned" ? args[2] : nil
      try Journal.complete(args[1], lesson == nil ? args[2] : "已保存技能 " + args[2] + "，待复跑验证",
                           lesson: lesson, token: args.count == 4 ? args[3] : nil)
      state.refreshJobs()
    case "teach" where args.count == 3:
      guard !pendingTeach, active == nil, waiting.isEmpty, state.canTeach else { throw Failure("请先结束当前任务、朗读或画板") }
      pendingTeach = true
      if args[2] == "defer" {
        Task { @MainActor in
          defer { pendingTeach = false }
          do { _ = try await state.teach(args[1], showHistory: false) }
          catch { state.failure(error.localizedDescription) }
        }
        return ["pid": getpid(), "confirmationRequested": true]
      }
      defer { pendingTeach = false }
      guard let id = try await state.teach(args[1], showHistory: false) else { throw Failure("已取消示教") }
      return ["id": id]
    case "board", "web", "preview", "record", "explore", "recognize":
      return try await execute(args, peer)
    default: throw Failure("不支持的 Dex 请求")
    }
    return status
  }

  func showSettings(_ tab: String) async throws {
    state.tab = SettingsTab(destination: tab)
    state.status = ""
    if !sharedDefaults.bool(forKey: "float.closed") { state.revealMini() }
    state.showSettings()
    state.speechSettings = false
    state.permissions = false
    if ["voice", "permissions"].contains(tab) {
      try await Task.sleep(for: .milliseconds(250))
      state.speechSettings = tab == "voice"
      state.permissions = tab == "permissions"
    }
  }

  private func execute(_ args: [String], _ peer: Peer) async throws -> Any {
    guard waiting.count < 64, !pendingTeach, state.teaching == nil else { throw Failure("队列已满或正在示教") }
    let ticket = UUID()
    waiting.append(ticket)
    defer { waiting.removeAll { $0 == ticket } }
    while active != nil || waiting.first != ticket {
      guard peer.connected else { throw Failure("调用已撤销") }
      try await Task.sleep(for: .milliseconds(50))
    }
    guard peer.connected, state.teaching == nil, !pendingTeach, !state.busy, !state.reading,
          !state.boardActive || args[0] == "board"
    else { throw Failure("请先结束当前示教、识别或画板") }
    waiting.removeFirst()
    active = args[0]
    state.executing = true
    defer { active = nil; state.executing = false; state.refreshJobs() }
    if args[0] == "web" {
      // The CLI keeps the lease open while its own Playwright child runs.
      peer.send(["result": ["pid": getpid()]])
      while peer.connected { try await Task.sleep(for: .milliseconds(50)) }
      throw Failure("浏览器任务已结束")
    }
    guard args.count >= 2 else { throw Failure("缺少操作参数") }
    if args[0] == "board" {
      let plan = args[1].isEmpty ? InkPlan("open") : try JSONDecoder().decode(
        InkPlan.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
      guard !["save", "close"].contains(plan.kind) else { throw Failure("请在已打开的画板中保存或关闭") }
      state.revealMini()
      try ScreenInk.shared.show(plan)
      return status
    }
    let work = Task { @MainActor in try await run(["dex"] + args) }
    let monitor = Task { @MainActor in
      while !Task.isCancelled {
        if !peer.connected { work.cancel(); return }
        try? await Task.sleep(for: .milliseconds(50))
      }
    }
    defer { monitor.cancel() }
    return try await work.value
  }
}
