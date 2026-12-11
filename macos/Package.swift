// swift-tools-version:5.10
// Harbor macOS — M1a。Swift 5 语言模式（Swift 6.3 编译器）。
// 无任何机器绝对路径：core 经 ../core 相对引用，链接参数由
// scripts/build-macos-app.sh 从 M0 link-line.txt 注入 -Xlinker。
import PackageDescription

let package = Package(
    name: "Harbor",
    platforms: [.macOS(.v13)],
    targets: [
        .systemLibrary(name: "CHarbor", path: "Sources/CHarbor"),
        .target(name: "HarborKit",
                dependencies: ["CHarbor"],
                path: "Sources/HarborKit"),
        .executableTarget(name: "Harbor",
                          dependencies: ["HarborKit"],
                          path: "Sources/Harbor"),
        // 构建期工具：linux SVG → AppIcon.icns + 菜单栏模板 PNG
        // （scripts/build-macos-app.sh 调用；纯 AppKit，不链 core）。
        .executableTarget(name: "IconGen",
                          path: "Sources/IconGen"),
        .target(name: "HarborFrameTestSupport", dependencies:["CHarbor"],
                path:"Tests/HarborFrameTestSupport",cSettings:[.headerSearchPath("private")]),
        .target(name:"HarborNetworkTestSupport",path:"Tests/HarborNetworkTestSupport"),
        .testTarget(name: "HarborTests",
                    dependencies: ["HarborKit", "CHarbor", "HarborNetworkTestSupport"],
                    path: "Tests/HarborTests"),
        .testTarget(name: "HarborAppTests",
                    dependencies: ["Harbor", "CHarbor", "HarborFrameTestSupport", "HarborNetworkTestSupport"],
                    path: "Tests/HarborAppTests"),
    ]
)
