import BudgetBridgeCore
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// ドラッグで運ぶ、案件の位置
struct CaseReference: Codable, Transferable {
    let items: [[String]]

    init(_ paths: [FolderPath]) { items = paths.map(\.components) }

    var paths: [FolderPath] { items.map { FolderPath($0) } }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .budgetBridgeCase)
    }
}

extension UTType {
    /// Resources/Info.plist にも書いてある
    static let budgetBridgeCase = UTType(exportedAs: "com.shinyaoguri.BudgetBridge.case")
}

/// 列や予算に落としたもの
///
/// 案件用と書類用に落とす先を 2 つ重ねると、片方しか効かないことがあるので、1 か所で両方を受ける。
enum DroppedItem: Equatable {
    case cases([FolderPath])
    case document(URL)

    static let types: [UTType] = [.budgetBridgeCase, .fileURL, .pdf, .image]

    /// 受け取れなければ `nil`
    @MainActor static func load(from provider: NSItemProvider) async -> DroppedItem? {
        if provider.hasItemConformingToTypeIdentifier(UTType.budgetBridgeCase.identifier) {
            guard let data = await data(of: .budgetBridgeCase, from: provider),
                let reference = try? JSONDecoder().decode(CaseReference.self, from: data)
            else { return nil }
            return .cases(reference.paths)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            guard let data = await data(of: .fileURL, from: provider),
                let url = URL(dataRepresentation: data, relativeTo: nil)
            else { return nil }
            return .document(url)
        }
        // Finder の PDF と画像、メールの添付など
        for type in [UTType.pdf, .image]
        where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            return await file(of: type, from: provider).map(DroppedItem.document)
        }
        return nil
    }

    @MainActor private static func data(of type: UTType, from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    /// 元の場所が分かればそれを、メールの添付のように中身だけなら写しの場所を返す
    @MainActor private static func file(of type: UTType, from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadInPlaceFileRepresentation(forTypeIdentifier: type.identifier) {
                file, isOriginal, _ in
                continuation.resume(
                    returning: isOriginal ? file : file.flatMap { try? ReceivedFiles.keep($0) })
            }
        }
    }
}

/// ほかのアプリから中身だけを受け取った書類の置き場。受け取ったものはすぐ消されるので、写しておく
enum ReceivedFiles {
    /// アプリごとに分け、ほかに開いているものの書類を消さない
    private static let folder = FileManager.default.temporaryDirectory
        .appending(path: "BudgetBridge-受け取り-\(ProcessInfo.processInfo.processIdentifier)")

    static func keep(_ file: URL) throws -> URL {
        let own = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let copy = own.appending(component: file.lastPathComponent, directoryHint: .notDirectory)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    /// やり直しで使うので、アプリを終えるまで残す
    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}

extension View {
    /// 案件と書類を落とせる場所にする。落とせるときは縁を出す
    func dropTarget(
        cornerRadius: CGFloat = 10, move: @escaping ([FolderPath]) -> Void,
        importDocuments: @escaping ([URL]) -> Void
    ) -> some View {
        modifier(DropTarget(cornerRadius: cornerRadius, move: move, importDocuments: importDocuments))
    }
}

private struct DropTarget: ViewModifier {
    @Environment(LedgerStore.self) private var store
    let cornerRadius: CGFloat
    let move: ([FolderPath]) -> Void
    let importDocuments: ([URL]) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.tint, lineWidth: 2)
                }
            }
            .onDrop(of: DroppedItem.types, isTargeted: $isTargeted) { providers in
                Task { await receive(providers) }
                return true
            }
    }

    private func receive(_ providers: [NSItemProvider]) async {
        var paths: [FolderPath] = []
        var documents: [URL] = []
        for provider in providers {
            switch await DroppedItem.load(from: provider) {
            case .cases(let found): paths += found
            case .document(let url): documents.append(url)
            case nil: store.problem = "受け取れないものがありました。いったん Finder に保存してから、もう一度落としてください"
            }
        }
        if !paths.isEmpty { move(paths) }
        if !documents.isEmpty { importDocuments(documents) }
    }
}
