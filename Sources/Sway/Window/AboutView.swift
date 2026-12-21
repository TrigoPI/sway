import AppKit
import SwiftUI

/// The app's icon, name, version and links.
struct AboutView: View {
    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            VStack(spacing: 6) {
                Text("Sway")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                Text("Version \(SwayInfo.version)")
                    .foregroundStyle(.secondary)
            }
            Text("A live wallpaper that sways, makes way for your mouse\nand flows around your desktop icons.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Link(destination: SwayInfo.website) {
                    Label("Website", systemImage: "safari")
                }
                Link(destination: SwayInfo.openMeteo) {
                    Label("Weather by Open-Meteo", systemImage: "cloud.sun")
                }
            }
            .buttonStyle(.bordered)
            Spacer(minLength: 0)
            Text("Sway runs on your Mac. Only the Meadow’s weather is looked up online, at Open-Meteo.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 24)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
