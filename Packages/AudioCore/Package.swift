// swift-tools-version:6.0
import PackageDescription

// AudioCore：CoreAudio HAL 直接輸出、裝置控制、bit-perfect 驗證。
// iOS 沒有 HAL：Sources/AudioCore/iOS/ 用 AVAudioSession＋RemoteIO 提供同名的 AudioDevice、OutputConfigurator 等，
// PlaybackEngine 與解碼、緩衝、gapless 兩邊共用。
// bitprobe 是 Phase 0 的命令列驗證工具，之後改播放引擎時用來跑 null test。
let package = Package(
    name: "AudioCore",
    platforms: [.macOS(.v14), .iOS("26.0")],
    products: [
        .library(name: "AudioCore", targets: ["AudioCore"]),
        .executable(name: "bitprobe", targets: ["bitprobe"]),
    ],
    targets: [
        .target(name: "CAtomic"),
        .target(name: "AudioCore", dependencies: ["CAtomic"]),
        .executableTarget(name: "bitprobe", dependencies: ["AudioCore"]),
        .testTarget(name: "AudioCoreTests", dependencies: ["AudioCore"]),
    ],
    swiftLanguageModes: [.v5]
)
