import Foundation

/// すでにある案件の書類から読んだ値。書類は、案件の中での名前で見分ける
public struct DocumentReadings: Sendable {
    private var waiting: Set<String> = []
    private var sources: [String: DocumentProposal.Source] = [:]
    /// 読み取りを頼まれたか
    public private(set) var isStarted = false

    public var isReading: Bool { !waiting.isEmpty }

    /// 今までに読めた値
    public var proposal: DocumentProposal {
        // 読み終わった順によって、案が変わらないようにする
        DocumentProposal(
            sources.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map(\.value))
    }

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

    mutating func forget(_ name: String) {
        waiting.remove(name)
        sources[name] = nil
        isStarted = !waiting.isEmpty || !sources.isEmpty
    }
}
