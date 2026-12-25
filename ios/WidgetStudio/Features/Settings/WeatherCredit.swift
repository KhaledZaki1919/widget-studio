import SwiftUI

/// The credit Open-Meteo's CC BY 4.0 licence asks for next to its weather (ADR-044).
struct WeatherCredit: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let site = URL(string: "https://open-meteo.com/") {
                Link("sources.weather", destination: site).accessibilityIdentifier("ax.credit.weather")
            }
            if let licence = URL(string: "https://creativecommons.org/licenses/by/4.0/") {
                Link("sources.licence", destination: licence).foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }
}
