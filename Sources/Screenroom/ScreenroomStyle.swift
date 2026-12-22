import AppKit
import SwiftUI

/// Screenroom is a private screening room: dark while a capture is showing, with
/// oxblood walls when the house lights are up. One lamp color marks what is on or
/// what acts. Red is kept for recording. The room looks the same in light and dark mode.
enum ScreenroomStyle {
    /// The lamp: the main action, and whatever is currently on.
    static let lamp = color(0xFFC45C)
    static let onLamp = color(0x260609)
    static let recording = color(0xFF5A47)

    static let wallTop = color(0x4A141B)
    static let wallBottom = color(0x2A090E)
    static let wall = LinearGradient(colors: [wallTop, wallBottom], startPoint: .top, endPoint: .bottom)
    /// The room with the lights down.
    static let dark = color(0x0B0506)
    /// The projection booth, where the capture controls are.
    static let booth = color(0x170507)

    static let ink = color(0xF6E7D3)
    static let quietInk = color(0xD3AA9C)
    static let hairline = color(0xF6E7D3).opacity(0.14)

    /// Tall, tight lettering like a cinema's front sign.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.compressed) }

    /// Letter spacing for display text. Arabic letters join, so spacing would break words apart.
    static func tracking(_ value: CGFloat) -> CGFloat { joinsLetters ? 0 : value }
    private static let joinsLetters = Bundle.main.preferredLocalizations.first
        .map { Locale.Language(identifier: $0).script == .arabic } ?? false

    private static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The one filled button on a screen.
struct LampButtonStyle: ButtonStyle {
    var tint = ScreenroomStyle.lamp
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(ScreenroomStyle.onLamp)
            .padding(.horizontal, height * 0.45)
            .frame(height: height)
            .background(tint, in: RoundedRectangle(cornerRadius: height * 0.26, style: .continuous))
            .brightness(configuration.isPressed ? -0.12 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

/// Text and symbol buttons that stay quiet until the pointer is on them.
struct QuietButtonStyle: ButtonStyle {
    var isOn = false
    var minWidth: CGFloat = 32
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(isOn ? ScreenroomStyle.lamp : ScreenroomStyle.ink)
            .padding(.horizontal, 7)
            .frame(minWidth: minWidth, minHeight: 32)
            .background(ScreenroomStyle.ink.opacity(configuration.isPressed ? 0.2 : isHovering && isEnabled ? 0.11 : 0),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

/// A short confirmation that leaves by itself.
struct Toast: View {
    let text: String?
    let clear: () -> Void

    var body: some View {
        ZStack {
            if let text, !text.isEmpty {
                Text(text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ScreenroomStyle.ink)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(ScreenroomStyle.booth, in: Capsule())
                    .overlay(Capsule().strokeBorder(ScreenroomStyle.hairline, lineWidth: 1))
                    .transition(.opacity)
                    .task(id: text) {
                        AccessibilityNotification.Announcement(text).post()
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        clear()
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: text)
        .allowsHitTesting(false)
    }
}
