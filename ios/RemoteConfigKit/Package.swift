// swift-tools-version: 6.1
import PackageDescription

// The only place that knows Firebase (ADR-053). A package of its own, so WidgetKitCore and the widget extension stay
// free of it, and so Firestore's large dependencies can be switched off (`traits: []`, effective from Xcode 26.4).
let package = Package(
    name: "RemoteConfigKit",
    platforms: [.iOS(.v17)],
    products: [.library(name: "RemoteConfigKit", targets: ["RemoteConfigKit"])],
    dependencies: [
        // Pinned; update deliberately. Needs Xcode 26.2 or later.
        .package(url: "https://github.com/firebase/firebase-ios-sdk.git", exact: "13.3.0", traits: []),
    ],
    targets: [
        .target(name: "RemoteConfigKit", dependencies: [
            .product(name: "FirebaseCore", package: "firebase-ios-sdk"),
            .product(name: "FirebaseRemoteConfig", package: "firebase-ios-sdk"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)
