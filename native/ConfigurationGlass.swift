import SwiftUI

// One compositor-backed blur for the window. Only the background is translucent,
// so text, toggles and focus rings keep their native contrast and hit targets.
final class WindowBackdrop: NSVisualEffectView {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    material = .sidebar
    blendingMode = .behindWindow
    state = .active
  }

  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct WindowFrost: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView { WindowBackdrop(frame: .zero) }

  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct ConfigurationBackground: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    if reduceTransparency || contrast == .increased {
      page
    } else {
      WindowFrost()
        .overlay {
          LinearGradient(
            colors: scheme == .dark
              ? [Color(red: 0.08, green: 0.11, blue: 0.18).opacity(0.34), .black.opacity(0.12)]
              : [Color.white.opacity(0.14), Color(red: 0.88, green: 0.93, blue: 1).opacity(0.08)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .allowsHitTesting(false)
    }
  }
}

private struct GlassGroup: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
    let dark = scheme == .dark
    if reduceTransparency || contrast == .increased {
      content.background(rail, in: RoundedRectangle(cornerRadius: 12))
    } else {
      content.background {
        shape.fill(.white.opacity(dark ? 0.085 : 0.52))
          .overlay(shape.strokeBorder(.white.opacity(dark ? 0.12 : 0.7), lineWidth: 1))
          .shadow(color: .black.opacity(dark ? 0.08 : 0.045), radius: 9, y: 3)
      }
    }
  }
}

// Use a deeper blue on pale glass and a brighter blue on dark glass.
let configurationTint = Color(nsColor: NSColor(name: nil) { appearance in
  appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    ? NSColor(srgbRed: 0.46, green: 0.73, blue: 1, alpha: 1)
    : NSColor(srgbRed: 0.10, green: 0.33, blue: 0.82, alpha: 1)
})

extension View {
  func configurationGroup() -> some View { modifier(GlassGroup()) }

  @ViewBuilder func configurationSheet() -> some View {
    self.presentationBackground(.regularMaterial)
  }
}

// A shared, inset list keeps the model name and actions on one horizontal line.
struct ModelList<Item: Identifiable, Row: View>: View {
  let items: [Item]
  @ViewBuilder let row: (Item) -> Row

  var body: some View {
    if !items.isEmpty {
      ModelRows(items: items, row: row).configurationGroup()
    }
  }
}

struct ModelRows<Item: Identifiable, Row: View>: View {
  let items: [Item]
  @ViewBuilder let row: (Item) -> Row

  var body: some View {
    VStack(spacing: 0) {
      ForEach(items) { item in
        if item.id != items.first?.id { Divider().padding(.leading, 55) }
        row(item).padding(.horizontal, 16).padding(.vertical, 13)
      }
    }
  }
}
