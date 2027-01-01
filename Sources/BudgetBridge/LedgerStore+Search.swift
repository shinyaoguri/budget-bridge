import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation

/// 検索している間だけ持つもの。終えたら捨て、フォルダにも Mac にも残さない (docs/decisions/0113)
struct CaseSearch {
    fileprivate(set) var text = "" {
        didSet { query = CaseQuery(text) }
    }
    /// `text` から作った条件。画面が何度も読むので、文字が変わったときにだけ作る。探す語が無ければ `nil`
    private(set) var query: CaseQuery?
    /// 探していなければ `nil`
    var index: CaseSearchIndex?
    /// 手元にあるメモを、一度は探し終えた。それまでは「見つからない」と言い切れない
    fileprivate(set) var hasReadMemos = false
    /// 手元に無いメモを取得している
    fileprivate(set) var isFetching = false
    /// 検索を始めるか終えるかしたら増やし、前の検索のために読んだものを捨てる
    fileprivate var session = 0
    /// 手元のメモを読み始めた回数。後から始めたほうだけを使う
    fileprivate var reads = 0
}

extension LedgerStore {
    /// 検索欄の文字
    var searchText: String {
        get { search.text }
        set {
            guard newValue != search.text else { return }
            let isStarting = !isSearching && CaseQuery(newValue) != nil
            // カンバンに隠れていた前の取引が、結果の横に突然出ないようにする
            if isStarting, !isShowingEdit { selectedCase = nil }
            search.text = newValue
            if isStarting {
                // 見えなくなるものを、選んだままにしない
                selection.clear()
                search.session += 1
                search.index = CaseSearchIndex(ledger ?? Ledger())
            } else if !isSearching {
                stopSearch(keeping: newValue)
            }
            closeUnfoundCase()
        }
    }

    /// カンバンやサマリーの代わりに、検索の結果を出しているか
    var isSearching: Bool { search.query != nil }

    var searchResults: [FoundCase] {
        guard let query = search.query else { return [] }
        return search.index?.results(for: query) ?? []
    }

    /// 結果の一覧へ移るときに呼ぶ。すでに結果のどれかを開いていれば、それを保つ
    ///
    /// - Returns: 結果があるか
    func selectFirstResult() -> Bool {
        let results = searchResults
        if let first = results.first, !results.contains(where: { $0.id == selectedCase }) {
            selectedCase = first.id
        }
        return !results.isEmpty
    }

    /// 左の一覧で選ばれて見えるもの。検索中は選ばれていないことにし、今の予算を押しても戻れるようにする
    var sidebarSelection: BudgetSelection? {
        get { isSearching ? nil : budgetSelection }
        set {
            // 検索を始めたときに、一覧が「何も選ばれていない」と書き戻すことがある
            if newValue == nil, isSearching { return }
            budgetSelection = newValue
        }
    }

    /// 打ち変えて結果から外れた取引の詳細を、見つかったもののように残さない。
    /// 内容を直して外れたときは、直した途端に閉じないように、開いたままにする
    private func closeUnfoundCase() {
        guard isSearching, let edit, !edit.hasUnsavedInput,
            !searchResults.contains(where: { $0.id == edit.card.id })
        else { return }
        selectedCase = nil
    }

    func endSearch() {
        if !search.text.isEmpty { stopSearch(keeping: "") }
    }

    /// 空白だけが残っていることもあるので、打たれた文字は消さない
    private func stopSearch(keeping text: String) {
        let session = search.session + 1
        search = CaseSearch()
        search.text = text
        search.session = session
    }

    /// 手元にあるメモを読んで、探すものに加える。検索中に、フォルダを読み直すたびに呼ぶ
    func readMemosForSearch() async {
        guard isSearching, let ledger else { return }
        search.reads += 1
        let (session, reads) = (search.session, search.reads)
        let folders = ledger.cards.compactMap { card in urls[card.id].map { (item: card.id, url: $0) } }
        let read = searchMemo
        let result = await onOwnThread {
            folders.map { folder in (folder.item, Result { try read(folder.url, false) }) }
        }
        guard session == search.session, reads == search.reads, case .success(let memos) = result,
            // 1 件ずつ変えると、そのたびに画面を作り直す
            var index = search.index
        else { return }
        for (item, memo) in memos { index.take(memo, of: item) }
        // 読んでいる間に、無くなった取引や改名された取引の分を捨てる
        index.follow(self.ledger ?? Ledger(), renames: [])
        search.index = index
        search.hasReadMemos = true
    }

    /// 手元に無いメモを、取得を待ちながら 1 件ずつ読む。検索を終えたら、次からは取得しない
    func fetchMemosForSearch() async {
        guard isSearching, !search.isFetching else { return }
        search.isFetching = true
        let session = search.session
        let read = searchMemo
        for item in search.index?.unreadMemos ?? [] {
            // 待っている間に、動かされたか改名された
            guard let folder = urls[item] else { continue }
            let memo = await onOwnThread { try read(folder, true) }
            guard session == search.session else { return }
            if urls[item] == folder { search.index?.take(memo, of: item) }
        }
        search.isFetching = false
    }
}

extension CaseSearchIndex {
    fileprivate mutating func take(_ memo: Result<MemoFile, any Error>, of item: FolderPath) {
        switch memo {
        case .success(.missing): setMemo("", of: item)
        case .success(.text(let text)): setMemo(text, of: item)
        // 推測した文でも、見つける手がかりにはなる
        case .success(.unsupported(let guess?)): setMemo(guess, of: item)
        case .success(.unsupported(nil)), .failure: failToReadMemo(of: item)
        }
    }
}
