// swift-tools-version: 6.2
// tools-version は CI の macOS ランナー (ci.yml の `swift` ジョブ) に入っている Xcode で通る版に合わせる。

import PackageDescription

let package = Package(
    name: "BudgetBridge",
    // 件名の要約に macOS 内蔵の言語モデルを使う見込みのため 26 以上にする (docs/decisions/0002)
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "BudgetBridge", targets: ["BudgetBridge"])
    ],
    targets: [
        // 名前の解釈と計算。画面にもファイルシステムにも触れない
        .target(name: "BudgetBridgeCore"),
        // 実際のフォルダの読み取りと変更。変更は FolderWriter だけが行う
        .target(name: "BudgetBridgeFiles", dependencies: ["BudgetBridgeCore"]),
        // 画面
        .executableTarget(name: "BudgetBridge", dependencies: ["BudgetBridgeCore", "BudgetBridgeFiles"]),
        .testTarget(name: "BudgetBridgeCoreTests", dependencies: ["BudgetBridgeCore"]),
        .testTarget(name: "BudgetBridgeFilesTests", dependencies: ["BudgetBridgeFiles"]),
        .testTarget(name: "BudgetBridgeTests", dependencies: ["BudgetBridge"]),
    ],
    swiftLanguageModes: [.v6]
)
