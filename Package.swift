// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Swapdeck",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Swapdeck",
            path: "Sources/Swapdeck",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
