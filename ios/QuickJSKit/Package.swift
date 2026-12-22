// swift-tools-version:5.9
import PackageDescription

// 可颂插件运行时：本地 SwiftPM 包（不需要 CocoaPods）。
// CQuickJS 内置 quickjs-ng v0.18.0 与 kesong_qjs 封装；QuickJSKit 是给 Runner 用的 Swift 包装。
let package = Package(
    name: "QuickJSKit",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "QuickJSKit", targets: ["QuickJSKit"]),
    ],
    targets: [
        .target(
            name: "CQuickJS",
            path: "Sources/CQuickJS",
            publicHeadersPath: "include",
            cSettings: [
                .define("_GNU_SOURCE"),
                .define("CONFIG_VERSION", to: "\"0.18.0\""),
                .unsafeFlags([
                    "-funsigned-char",
                    "-Wno-unused-parameter",
                    "-Wno-sign-compare",
                    "-Wno-implicit-fallthrough",
                    "-Wno-format",
                    "-Wno-unused-result",
                    "-Wno-unused-but-set-variable",
                    "-Wno-missing-field-initializers",
                    "-Wno-array-bounds",
                    "-Wno-stringop-truncation",
                ]),
            ]
        ),
        .target(
            name: "QuickJSKit",
            dependencies: ["CQuickJS"],
            path: "Sources/QuickJSKit"
        ),
    ]
)