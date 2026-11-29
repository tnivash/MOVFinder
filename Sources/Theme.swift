import SwiftUI

/// The app's dark cinema look.
enum Theme {
    static let accent = Color(red: 1.0, green: 0.36, blue: 0.40)
    static let gradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.30, blue: 0.38), Color(red: 1.0, green: 0.58, blue: 0.25)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct CinemaBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.04, blue: 0.07)
            RadialGradient(colors: [Color(red: 0.45, green: 0.10, blue: 0.28).opacity(0.75), .clear],
                           center: .top, startRadius: 0, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

/// The main action on a screen.
struct BigButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.bold())
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(.white)
            .background(Theme.gradient, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
    }
}

/// A square button with an icon above its name.
struct TileButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).frame(height: 28).foregroundStyle(Theme.accent)
                Text(title).font(.caption).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }
}
