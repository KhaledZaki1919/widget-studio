import SwiftUI

/// The credit MET Norway's CC BY 4.0 licence asks for next to its weather (ADR-044, ADR-051).
struct WeatherCredit: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let site = URL(string: "https://api.met.no/") {
                Link("sources.weather", destination: site).accessibilityIdentifier("ax.credit.weather")
            }
            if let licence = URL(string: "https://creativecommons.org/licenses/by/4.0/") {
                Link("sources.licence", destination: licence).foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }
}
