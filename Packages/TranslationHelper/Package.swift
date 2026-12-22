// swift-tools-version: 6.2
import PackageDescription

let strictSwift: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault")
]

// The process that holds a local translation model (Contents/Helpers in the app). A package of
// its own: MLX takes minutes to compile and only this process needs it. The GPU kernels are
// built by xcodebuild, not by `swift build`; see scripts/build-app.sh.
let package = Package(
    name: "TranslationHelper",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "rimelingo-translate", targets: ["rimelingo-translate"])],
    dependencies: [
        .package(path: "../RimeLingoKit"),
        // Without the default trait: that one is for models spread over several Macs.
        .package(url: "https://github.com/ml-explore/mlx-swift.git", .upToNextMinor(from: "0.33.1"), traits: [])
    ],
    targets: [
        // Tencent's Hy-MT3 on MLX: tokenizer, network and greedy decoding.
        .target(name: "HyMT3", dependencies: [.product(name: "MLX", package: "mlx-swift")], swiftSettings: strictSwift),
        .executableTarget(
            name: "rimelingo-translate",
            dependencies: ["HyMT3", .product(name: "RimeLingoCore", package: "RimeLingoKit")],
            swiftSettings: strictSwift),
        .testTarget(name: "HyMT3Tests", dependencies: ["HyMT3"])
    ]
)
