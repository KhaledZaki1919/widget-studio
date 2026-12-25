import Foundation

/// What the app opens or does itself when a widget is tapped, without a Shortcut (ADR-044).
public enum DirectActions {
    /// The links to try for an action, in order; the first one that opens wins.
    public static func links(for action: String) -> [String] { table[action] ?? [] }

    private static let table = [
        "camera.open": ["camera://"],
        "qr.scan": ["camera://"],
        "assistant.open": ["chatgpt://", "googlegemini://", "claude://"],
        "calendar.open": ["calshow://"],
        "reminders.open": ["x-apple-reminderkit://"],
        "weather.open": ["weather://"],
        "alarm.open": ["clock-alarm://"],
        "clock.open": ["clock-worldclock://"],
        "health.open": ["x-apple-health://"],
        "media.open": ["music://"],
    ]

    /// The direct action behind a tile's Shortcut name, when the name says exactly that ("Camera", "الكشاف").
    /// Such a tile works without the Shortcut; one the user did link still runs.
    public static func action(shortcutName name: String) -> String? { names[TileSetupState.key(name)] }

    private static let names = [
        "camera": "camera.open", "open camera": "camera.open", "كاميرا": "camera.open", "الكاميرا": "camera.open",
        "qr": "qr.scan", "scan qr": "qr.scan", "qr code": "qr.scan", "مسح qr": "qr.scan",
        "torch": "system.toggle.torch", "flashlight": "system.toggle.torch", "كشاف": "system.toggle.torch", "الكشاف": "system.toggle.torch",
        "brightness up": "brightness.up", "brightness down": "brightness.down", "assistant": "assistant.open",
    ]
}
