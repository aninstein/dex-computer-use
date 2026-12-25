import SwiftUI

@MainActor
enum Brand {
  private static var folder: URL {
    #if SHOWCASE
      return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("bin/ShowcaseBrand")
    #else
      return Bundle.main.resourceURL!.appendingPathComponent("Brand")
    #endif
  }

  private static func asset(_ file: String, size: CGFloat) -> NSImage {
    let image = NSImage(contentsOf: folder.appendingPathComponent(file)) ?? NSImage()
    image.size = NSSize(width: size, height: size)
    image.accessibilityDescription = appDisplayName
    return image
  }

  static let light = asset("light.svg", size: 32)
  static let dark = asset("dark.svg", size: 32)
  static let menu: NSImage = {
    let image = asset("mono.svg", size: 20)
    image.isTemplate = true
    return image
  }()

  static func setDockIcon(_ scheme: ColorScheme) {
    NSApp.applicationIconImage =
      scheme == .dark
      ? NSImage(contentsOf: folder.appendingPathComponent("Dark.icns")) : nil
  }

  // Only the visible, running companion requests the motion frames.
  private struct Motion: Decodable {
    let seconds: Double
    let images: [String]
  }
  private static var cache: [String: (duration: Double, images: [NSImage])] = [:]

  static func frame(dark: Bool, elapsed: TimeInterval) -> NSImage {
    let name = dark ? "dark" : "light"
    if cache[name] == nil,
      let data = try? Data(contentsOf: folder.appendingPathComponent(name + ".json")),
      let motion = try? JSONDecoder().decode(Motion.self, from: data)
    {
      cache[name] = (motion.seconds, motion.images.compactMap { NSImage(data: Data($0.utf8)) })
    }
    guard let loop = cache[name], loop.duration > 0, !loop.images.isEmpty else {
      return dark ? Self.dark : light
    }
    // Begin at the end of the opening hold so short tasks show motion too.
    let phase = (max(0, elapsed) / loop.duration + 0.18).truncatingRemainder(dividingBy: 1)
    return loop.images[min(Int(phase * Double(loop.images.count)), loop.images.count - 1)]
  }
}

struct Logo: View {
  var size: CGFloat = 26
  var running = false
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date()

  var body: some View {
    Group {
      if running && !reduceMotion {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tick in
          let phase = tick.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 1.3)
          let jump = phase < 0.48 ? -6 * sin(.pi * phase / 0.48) :
            phase < 0.72 ? -1.6 * sin(.pi * (phase - 0.48) / 0.24) : 0
          Image(
            nsImage: Brand.frame(dark: scheme == .dark, elapsed: tick.date.timeIntervalSince(start))
          )
          .resizable().offset(y:jump)
        }.onAppear { start = Date() }
      } else {
        Image(nsImage: scheme == .dark ? Brand.dark : Brand.light).resizable()
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
  }
}
