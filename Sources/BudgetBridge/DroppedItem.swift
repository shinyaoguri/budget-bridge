import BudgetBridgeCore
import BudgetBridgeFiles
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

    static let documentTypes: [UTType] = [.fileURL, .pdf, .image]
    static let types = [.budgetBridgeCase] + documentTypes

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

    /// 書類を読む。ここに写しておいたものは元の場所が無いので、案件に入れても片付けない
    ///
    /// - Parameter keepsOriginal: ほかの書類も、元を残す
    static func read(
        _ url: URL, keepsOriginal: Bool = false
    ) throws(DocumentProblem) -> (document: SourceDocument, data: Data) {
        let isReceived = url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/")
        return try SourceDocument.read(url, keepsOriginal: keepsOriginal || isReceived)
    }

    /// やり直しで使うので、アプリを終えるまで残す
    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}

extension View {
    /// 案件と書類を落とせる場所にする。落とせるときは縁を出す
    ///
    /// 列の中のカードのように重ねるときは、内側も両方を受ける。片方だけを受けると、もう片方が効かないことがある。
    ///
    /// - Parameters:
    ///   - isInside: 案件は外側の場所に落としたことになる。案件を重ねたときの縁も、外側に出す
    ///   - move: 案件を受けないなら `nil`
    func dropTarget(
        cornerRadius: CGFloat = Look.panelRadius, isInside: Bool = false, move: (([FolderPath]) -> Void)?,
        importDocuments: @escaping ([URL]) -> Void
    ) -> some View {
        modifier(
            DropTarget(
                cornerRadius: cornerRadius, isInside: isInside, move: move, importDocuments: importDocuments))
    }
}

/// 案件を、中の場所の上に重ねているか
private struct CasesOverInside: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct DropTarget: ViewModifier {
    enum Hovering { case cases, documents }

    @Environment(LedgerStore.self) private var store
    let cornerRadius: CGFloat
    let isInside: Bool
    let move: (([FolderPath]) -> Void)?
    let importDocuments: ([URL]) -> Void
    @State private var hovering: Hovering?
    @State private var hasCasesInside = false

    private var isHighlighted: Bool {
        switch hovering {
        case .documents: true
        case .cases: !isInside
        case nil: hasCasesInside
        }
    }

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(CasesOverInside.self) { hasCasesInside = $0 }
            .overlay {
                if isHighlighted {
                    RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.tint, lineWidth: 2)
                }
            }
            .onDrop(
                of: move == nil ? DroppedItem.documentTypes : DroppedItem.types,
                delegate: Receiver(hovering: $hovering) { providers in Task { await receive(providers) } }
            )
            .preference(key: CasesOverInside.self, value: isInside && hovering == .cases)
    }

    private struct Receiver: DropDelegate {
        @Binding var hovering: Hovering?
        let receive: ([NSItemProvider]) -> Void

        func dropEntered(info: DropInfo) {
            hovering = info.hasItemsConforming(to: [.budgetBridgeCase]) ? .cases : .documents
        }

        func dropExited(info: DropInfo) { hovering = nil }

        func performDrop(info: DropInfo) -> Bool {
            hovering = nil
            receive(info.itemProviders(for: DroppedItem.types))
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
        if !paths.isEmpty { move?(paths) }
        if !documents.isEmpty { importDocuments(documents) }
    }
}
