// swift-tools-version: 6.2
// tools-version は CI の macOS ランナー (ci.yml の `swift` ジョブ) に入っている Xcode で通る版に合わせる。

import PackageDescription

let package = Package(
    name: "BudgetBridge",
    // 件名の要約に macOS 内蔵の言語モデルを使う見込みのため 26 以上にする (docs/decisions/0002)
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "BudgetBridgeCore", targets: ["BudgetBridgeCore"])
    ],
    targets: [
        // 名前の解釈と計算。画面にもファイルシステムにも触れない
        .target(name: "BudgetBridgeCore"),
        .testTarget(
            name: "BudgetBridgeCoreTests",
            dependencies: ["BudgetBridgeCore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
