import SwiftUI
import SwayEngine

/// The weather the Meadow shows (the real one or a forced one) and the place
/// it is for, which also gives the Ocean and the web themes their sun.
struct WeatherSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var city = ""
    @State private var isLooking = false
    @State private var failure: String?

    private var weather: WeatherController { model.weather }

    var body: some View {
        SectionPage(
            title: "Weather",
            subtitle: "The Meadow shows the weather outside, or one you pick. The place also gives the Meadow, the Ocean and web themes their sunrise and sunset."
        ) {
            if Weather.Override.launch != nil {
                Label("SWAY_WEATHER is set: it overrides the weather picked here.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Sky")
                    .font(.headline)
                    .padding(.leading, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 10)], spacing: 10) {
                    WeatherTile(
                        symbol: "location.fill",
                        title: "Auto",
                        detail: autoDetail,
                        isSelected: weather.choice == .auto
                    ) { model.setWeather(.auto) }
                    ForEach(Weather.Condition.allCases, id: \.self) { condition in
                        WeatherTile(
                            symbol: condition.symbol,
                            title: condition.title,
                            detail: nil,
                            isSelected: weather.choice == .forced(condition)
                        ) { model.setWeather(.forced(condition)) }
                    }
                }
            }

            SettingsGroup(
                title: "Place",
                footer: "Only the city you type, and the place rounded to about a kilometre, are sent to Open-Meteo. Themes other than the Meadow never ask for your location."
            ) {
                SettingsRow(symbol: "mappin.and.ellipse", tint: .red, title: placeTitle, detail: placeDetail) {
                    if weather.place != nil {
                        Button("Use My Location") { model.useMyLocation() }
                    }
                }
                SettingsRow(symbol: "building.2", tint: .blue, title: "City", detail: failure, showsDivider: false) {
                    HStack(spacing: 8) {
                        TextField("Paris", text: $city)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                            .onSubmit(setCity)
                        if isLooking {
                            ProgressView().controlSize(.small)
                        }
                        Button("Set", action: setCity)
                            .disabled(city.trimmingCharacters(in: .whitespaces).isEmpty || isLooking)
                    }
                }
            }
        }
        .onAppear { city = weather.place?.name ?? "" }
    }

    private var autoDetail: String {
        guard let observed = weather.observed else { return "Real weather" }
        guard let temperature = weather.temperature else { return observed.condition.title }
        return "\(observed.condition.title) · \(Int(temperature.rounded()))°"
    }

    private var placeTitle: String {
        weather.locationTitle.replacingOccurrences(of: "Location: ", with: "")
    }

    private var placeDetail: String {
        if WeatherController.launchCoordinate != nil { return "Set by SWAY_LOCATION." }
        if weather.place != nil { return "The city you typed." }
        return "Your Mac’s location, asked only while the Meadow shows the real weather."
    }

    private func setCity() {
        let name = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isLooking else { return }
        isLooking = true
        failure = nil
        model.findPlace(named: name) { problem in
            isLooking = false
            failure = problem
            if problem == nil { city = weather.place?.name ?? name }
        }
    }
}

/// One weather to pick: a symbol, a name, and what it is now for Auto.
private struct WeatherTile: View {
    let symbol: String
    let title: String
    let detail: String?
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 26))
                    .frame(height: 30)
                VStack(spacing: 2) {
                    Text(title).font(.callout.weight(.medium))
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(isHovered ? 0.07 : 0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }
}

private extension Weather.Condition {
    var symbol: String {
        switch self {
        case .clear: "sun.max.fill"
        case .partlyCloudy: "cloud.sun.fill"
        case .overcast: "cloud.fill"
        case .fog: "cloud.fog.fill"
        case .drizzle: "cloud.drizzle.fill"
        case .rain: "cloud.rain.fill"
        case .snow: "cloud.snow.fill"
        case .thunderstorm: "cloud.bolt.rain.fill"
        }
    }
}
