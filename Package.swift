// swift-tools-version: 6.2
// tools-version は CI の macOS ランナー (ci.yml の `swift` ジョブ) に入っている Xcode で通る版に合わせる。

import PackageDescription

let package = Package(
    name: "BudgetBridge",
    // 件名の案に macOS 内蔵の言語モデルを使うため 26 以上にする (docs/decisions/0002)
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "BudgetBridge", targets: ["BudgetBridge"]),
        .executable(name: "measure-documents", targets: ["MeasureDocuments"]),
    ],
    dependencies: [
        // アプリの更新 (docs/decisions/0034)。同梱と署名の手順が版で変わるので、版を固定する
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        // 名前の解釈と計算。画面にもファイルシステムにも触れない
        .target(name: "BudgetBridgeCore"),
        // 実際のフォルダの読み取りと変更。変更は FolderWriter だけが行う
        .target(name: "BudgetBridgeFiles", dependencies: ["BudgetBridgeCore"]),
        // PDF と写真の文字の読み取りと、件名の案。すべて Mac の中で行う
        .target(name: "BudgetBridgeDocuments", dependencies: ["BudgetBridgeCore"]),
        // 読み取りの精度を手元で測る道具。アプリには入れない
        .executableTarget(
            name: "MeasureDocuments",
            dependencies: ["BudgetBridgeCore", "BudgetBridgeDocuments", "BudgetBridgeFiles"]),
        // 画面
        .executableTarget(
            name: "BudgetBridge",
            dependencies: [
                "BudgetBridgeCore", "BudgetBridgeDocuments", "BudgetBridgeFiles",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            // build-app.sh が Sparkle.framework を置く場所
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]),
        .testTarget(name: "BudgetBridgeCoreTests", dependencies: ["BudgetBridgeCore"]),
        .testTarget(name: "BudgetBridgeFilesTests", dependencies: ["BudgetBridgeFiles"]),
        .testTarget(name: "BudgetBridgeDocumentsTests", dependencies: ["BudgetBridgeDocuments"]),
        .testTarget(name: "MeasureDocumentsTests", dependencies: ["MeasureDocuments"]),
        .testTarget(
            name: "BudgetBridgeTests", dependencies: ["BudgetBridge"],
            // テストがソースの場所から読む
            exclude: ["FailureMessages.txt"]),
    ],
    swiftLanguageModes: [.v6]
)
