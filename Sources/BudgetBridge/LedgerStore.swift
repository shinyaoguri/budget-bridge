import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Observation

/// 読み取った結果と、読み直しの管理。
@MainActor @Observable
final class LedgerStore {
    typealias Scan = @Sendable (_ root: URL, _ fetching: Bool) throws -> FolderScan

    private(set) var root: URL?
    /// 一度も読めていなければ `nil`。読み直せなくなっても、前の結果を残す
    private(set) var ledger: Ledger?
    private(set) var urls: [FolderPath: URL] = [:]
    private(set) var isFetching = false
    /// ルートを読めないときの理由
    private(set) var failure: String?
    private(set) var lastRead: Date?

    @ObservationIgnored private var isReadingLocal = false
    /// ルートを選び直したら増やし、前のルートの読み取り結果を捨てる
    @ObservationIgnored private var generation = 0
    /// 取得を待っている間に、手元の分を読み直した回数
    @ObservationIgnored private var localReads = 0
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scan: Scan

    private static let rootKey = "rootPath"

    init(
        defaults: UserDefaults = .standard,
        scan: @escaping Scan = { try FolderScanner.scan($0, fetching: $1) }
    ) {
        self.defaults = defaults
        self.scan = scan
        root = defaults.string(forKey: Self.rootKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    func choose(_ url: URL) async {
        defaults.set(url.path, forKey: Self.rootKey)
        generation += 1
        root = url
        ledger = nil
        urls = [:]
        failure = nil
        lastRead = nil
        isReadingLocal = false
        isFetching = false
        await refresh()
    }

    /// 手元にある分をすぐ見せ、足りない分があれば取得しながら読み直す。
    ///
    /// 取得はオフラインだと長く止まることがある。止まっている間も、手元の分の読み直しは続ける。
    func refresh() async {
        guard let root, !isReadingLocal else { return }
        let current = generation
        isReadingLocal = true
        let local = await run(root, fetching: false)
        guard current == generation else { return }
        isReadingLocal = false
        localReads += 1

        if case .success(let found) = local {
            let ledger = Ledger.read(root: found.root)
            // 前に見えていた場所が一瞬「未取得」に戻らないよう、取得を待てるときは待つ
            let known = Set(self.ledger?.unread ?? [])
            if self.ledger == nil || isFetching || known.isSuperset(of: ledger.unread) {
                show(ledger, urls: found.urls)
            }
            if ledger.unread.isEmpty { return }
        }
        guard !isFetching else { return }

        isFetching = true
        let startedAt = localReads
        let fetched = await run(root, fetching: true)
        guard current == generation else { return }
        isFetching = false
        switch fetched {
        case .success(let found):
            if localReads == startedAt {
                show(Ledger.read(root: found.root), urls: found.urls)
            } else {
                // 待っている間に新しい状態を読んでいるので、古い結果で上書きしない
                await refresh()
            }
        case .failure(let error):
            failure = error.localizedDescription
        }
    }

    private func show(_ ledger: Ledger, urls: [FolderPath: URL]) {
        failure = nil
        lastRead = .now
        if self.ledger != ledger { self.ledger = ledger }
        if self.urls != urls { self.urls = urls }
    }

    /// 取得で長く止まることがあるので、Swift の並行処理が使うスレッドを塞がない
    private func run(_ root: URL, fetching: Bool) async -> Result<FolderScan, any Error> {
        let scan = scan
        return await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(returning: Result { try scan(root, fetching) })
            }
        }
    }
}
