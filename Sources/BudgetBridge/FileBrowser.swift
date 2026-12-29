import BudgetBridgeFiles
import Foundation
import Observation

/// クイックルックに出す書類
struct PreviewedFile: Equatable {
    let name: String
    /// まだ手元に無ければ `nil`。その間、クイックルックは読み込み中と出す
    let url: URL?
}

/// 「中の書類」で選んでいる書類と、クイックルックに出すための取得。書類は変えない
@MainActor @Observable final class FileBrowser {
    typealias Fetch = @Sendable (_ file: URL) throws -> Void

    private enum Fetching: Equatable {
        case waiting, done
        case failed(String)
    }

    private var files: [CaseFile] = []
    /// 選んでいる書類の名前。案件が動くと場所は変わるので、場所では覚えない
    private(set) var selection: String?
    private var fetches: [URL: Fetching] = [:]
    @ObservationIgnored private let fetch: Fetch
    /// クイックルックを出しているか。出していない間は、選んだだけでダウンロードを起こさない
    @ObservationIgnored private let isPreviewing: () -> Bool

    init(
        fetch: @escaping Fetch = { try SourceDocument.fetch($0) },
        isPreviewing: @escaping () -> Bool = { PreviewPanel.isOpen }
    ) {
        self.fetch = fetch
        self.isPreviewing = isPreviewing
    }

    private var selected: CaseFile? { files.first { $0.name == selection } }

    /// 選んでいる書類。選んでいなければ `nil`
    var preview: PreviewedFile? {
        selected.map { file in
            // 取得できなくても、待たせ続けずにアイコンと名前を出す
            let isWaiting = [nil, .waiting].contains(fetches[file.url])
            return PreviewedFile(name: file.name, url: isWaiting ? nil : file.url)
        }
    }

    /// 選んでいる書類を取得できなかった理由
    var problem: String? {
        guard let selected, case .failed(let reason) = fetches[selected.url] else { return nil }
        return reason
    }

    /// 読み直した一覧に合わせる。同じ名前の書類が残っていれば、選んだままにする
    func follow(_ files: [CaseFile]) {
        self.files = files
        if selected == nil { selection = nil }
        fetchIfPreviewing()
    }

    func select(_ file: CaseFile) {
        selection = file.name
        fetchIfPreviewing()
    }

    /// 前 (負) か後ろの書類を選ぶ。まだ選んでいなければ、その向きの端から始める。端では動かない
    func move(by offset: Int) {
        guard !files.isEmpty else { return }
        let index = files.firstIndex { $0.name == selection }
        let next = index.map { $0 + offset } ?? (offset > 0 ? 0 : files.count - 1)
        if files.indices.contains(next) { select(files[next]) }
    }

    /// クイックルックに出す書類を決めて、取得を始める。選んでいなければ先頭にする
    ///
    /// - Returns: 出すものがあるか
    func prepare() -> Bool {
        if selected == nil { move(by: 1) }
        guard let selected else { return false }
        startFetching(selected)
        return true
    }

    private func fetchIfPreviewing() {
        if isPreviewing(), let selected { startFetching(selected) }
    }

    /// 前に取得できなかったものは、もう一度試す
    private func startFetching(_ file: CaseFile) {
        guard ![.waiting, .done].contains(fetches[file.url]) else { return }
        fetches[file.url] = .waiting
        let fetch = fetch
        Task {
            switch await onOwnThread({ try fetch(file.url) }) {
            case .success: fetches[file.url] = .done
            case .failure(let error):
                let problem = error as? DocumentProblem ?? .other(error.localizedDescription)
                fetches[file.url] = .failed(problem.message(for: file.name))
            }
        }
    }
}
