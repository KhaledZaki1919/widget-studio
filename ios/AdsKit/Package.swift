// swift-tools-version: 6.1
import PackageDescription

// The only place that knows Google's ads and consent SDKs (ADR-054), linked to the app and never to the widget extension.
let package = Package(
    name: "AdsKit",
    platforms: [.iOS(.v17)],
    products: [.library(name: "AdsKit", targets: ["AdsKit"])],
    dependencies: [
        // Pinned; update deliberately, together with the SKAdNetwork list in project.yml.
        .package(url: "https://github.com/googleads/swift-package-manager-google-mobile-ads.git", exact: "13.13.0"),
        .package(url: "https://github.com/googleads/swift-package-manager-google-user-messaging-platform.git", exact: "3.1.0"),
    ],
    targets: [
        .target(name: "AdsKit", dependencies: [
            .product(name: "GoogleMobileAds", package: "swift-package-manager-google-mobile-ads"),
            .product(name: "GoogleUserMessagingPlatform", package: "swift-package-manager-google-user-messaging-platform"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)
