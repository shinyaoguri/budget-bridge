import Foundation

/// すでにある案件の書類から読んだ値。書類は、案件の中での名前で見分ける
public struct DocumentReadings: Sendable {
    private var waiting: Set<String> = []
    private var sources: [String: DocumentProposal.Source] = [:]
    /// 件名の案を待っている書類
    private var suggesting: String?
    /// 読み取りを頼まれたか
    public private(set) var isStarted = false

    /// まだ値が増えるかもしれないか
    public var isReading: Bool { !waiting.isEmpty || suggesting != nil }

    /// 今までに読めた値
    public var proposal: DocumentProposal {
        DocumentProposal(sorted.map(\.value))
    }

    /// 読み終わった順によって、案が変わらないようにする
    private var sorted: [(key: String, value: DocumentProposal.Source)] {
        sources.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }

    /// 次に件名の案を頼む書類
    var nextToTitle: String? { DocumentProposal.nextToTitle(sorted, source: \.value)?.key }

    mutating func start(_ names: [String]) {
        waiting.formUnion(names)
        for name in names { sources[name] = nil }
        isStarted = isStarted || !names.isEmpty
    }

    /// 頼まれていないものや、読んでいる間に無くなったものは受け取らない
    mutating func update(_ name: String, with source: DocumentProposal.Source) {
        if waiting.contains(name) { sources[name] = source }
    }

    mutating func finish(_ name: String) { waiting.remove(name) }

    mutating func startSuggesting(_ name: String) { suggesting = name }

    /// 待っている間に無くなったか、読み直した書類の案は受け取らない
    mutating func suggest(_ title: String, for name: String) {
        guard suggesting == name else { return }
        suggesting = nil
        sources[name]?.title = title
    }

    mutating func forget(_ name: String) {
        waiting.remove(name)
        sources[name] = nil
        if suggesting == name { suggesting = nil }
        isStarted = !waiting.isEmpty || !sources.isEmpty
    }
}
