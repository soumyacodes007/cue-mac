import AppKit
import SwiftUI

/// Cue's look: near-black, hairline borders, white ink, one white primary button.
enum Theme {
    static let canvas = Color(hex: 0x0B0B0C)
    static let surface = Color(hex: 0x131315)
    static let raised = Color(hex: 0x1C1C1F)
    static let hairline = Color(hex: 0x2A2A2E)
    static let ink = Color(hex: 0xF4F4F5)
    static let secondary = Color(hex: 0x9A9AA0)
    static let tertiary = Color(hex: 0x5F5F66)
    static let warning = Color(hex: 0xE8B04B)
    static let good = Color(hex: 0x5BD68A)

    static let nsCanvas = NSColor(hex: 0x0B0B0C)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.black)
            .padding(.horizontal, 18)
            .frame(height: 32)
            .background(Capsule().fill(Theme.ink.opacity(configuration.isPressed ? 0.8 : 1)))
            .contentShape(Capsule())
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(Theme.raised.opacity(configuration.isPressed ? 0.6 : 1)))
            .overlay(Capsule().strokeBorder(Theme.hairline))
            .contentShape(Capsule())
    }
}

struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(configuration.isPressed ? Theme.ink : Theme.secondary)
            .padding(.horizontal, 6)
            .frame(height: 26)
            .contentShape(Rectangle())
    }
}

/// A toggle drawn as a small monochrome switch.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                configuration.label
                Spacer(minLength: 12)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Theme.ink : Theme.raised)
                        .overlay(Capsule().strokeBorder(configuration.isOn ? Color.clear : Theme.hairline))
                    Circle().fill(configuration.isOn ? Color.black : Theme.secondary)
                        .padding(3)
                }
                .frame(width: 34, height: 20)
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
