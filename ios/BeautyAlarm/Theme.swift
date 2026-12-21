import SwiftUI
import UIKit

/// The web app's palette, in both appearances.
extension Color {
    static let page = Color(light: 0xFDF7F9, dark: 0x171216)
    static let surface = Color(light: 0xFFFFFF, dark: 0x221A1E)
    static let surfaceAlt = Color(light: 0xF7EDF1, dark: 0x2C2126)
    static let edge = Color(light: 0xE7D3DA, dark: 0x3A2C32)
    static let ink = Color(light: 0x2C1E23, dark: 0xF3E9EC)
    static let inkMuted = Color(light: 0x7A6670, dark: 0xA89098)
    static let accent = Color(light: 0xB5476D, dark: 0xE78AA8)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x2C1E23)
    static let morning = Color(light: 0xD98324, dark: 0xE8A95C)
    static let night = Color(light: 0x4C5C9B, dark: 0x8D9AD4)
    static let danger = Color(light: 0xB03030, dark: 0xE2807F)

    /// Heatmap steps. 0 is "nothing due" and sits outside the ramp.
    static let levels = [
        surfaceAlt,
        Color(light: 0xD99EB4, dark: 0x7D3C55),
        Color(light: 0xC87693, dark: 0xA04F72),
        Color(light: 0xB0426A, dark: 0xC9799B),
        Color(light: 0x7D2C49, dark: 0xEAA8C0),
    ]

    private init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// At least 44pt tall: this is used one-handed, half awake.
struct ActionButtonStyle: ButtonStyle {
    var prominent = false
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 16)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .foregroundStyle(prominent ? Color.onAccent : Color.ink)
            .background(prominent ? Color.accent : Color.surfaceAlt, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    func card(tint: Color? = nil) -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((tint ?? .clear).opacity(0.1))
            .background(Color.surface)
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(tint?.opacity(0.4) ?? Color.edge)
            }
    }

    func errorAlert() -> some View { modifier(ErrorAlert()) }
}

/// Applied to the root and to each sheet, because an alert cannot appear from
/// behind a sheet.
private struct ErrorAlert: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert(
            "That did not work",
            isPresented: Binding(
                get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct SectionTitle: View {
    var text: String
    var dot: Color = .inkMuted
    var trailing = ""

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(text).font(.headline)
            Spacer()
            Text(trailing).font(.footnote).monospacedDigit().foregroundStyle(Color.inkMuted)
        }
        .foregroundStyle(Color.ink)
        .padding(.top, 14)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// "08:00" or "8:00 AM", as the device prefers.
func clock(_ minute: Int) -> String {
    clockDate(minute).formatted(date: .omitted, time: .shortened)
}

/// Any date carrying this wall-clock time, for formatting and pickers.
func clockDate(_ minute: Int) -> Date {
    // A fixed winter day, clear of any daylight-saving gap.
    Calendar(identifier: .gregorian).date(
        from: DateComponents(year: 2026, month: 1, day: 15, hour: minute / 60, minute: minute % 60))!
}
