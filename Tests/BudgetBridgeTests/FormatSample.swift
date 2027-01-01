import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// `Tests/Samples/` にある、前の版のアプリで使われていたフォルダの見本 (docs/decisions/0098)。
///
/// リリースに入った見本は変えない。読めるものを増やしたときは、新しいファイルを足す。
struct FormatSample: Decodable {
    /// ディスク上の名前。区切りは `/`
    let folders: [String]
    let files: [String: String]?
    let meaning: FolderMeaning

    static let directory = URL(filePath: #filePath, directoryHint: .notDirectory)
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Samples")

    /// `format-1/names.json` のような名前
    static let names: [String] = {
        let paths = (try? FileManager.default.subpathsOfDirectory(atPath: directory.path)) ?? []
        return paths.filter { $0.hasPrefix("format-") && $0.hasSuffix(".json") }.sorted()
    }()

    init(named name: String) throws {
        self = try JSONDecoder().decode(
            Self.self, from: Data(contentsOf: Self.directory.appending(path: name)))
    }

    private enum CodingKeys: CodingKey { case folders, files, meaning }

    func write(to root: URL) throws {
        for folder in folders {
            try FileManager.default.createDirectory(
                at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        for (path, text) in files ?? [:] { try Data(text.utf8).write(to: root.appending(path: path)) }
    }
}

/// フォルダから読み取れる意味。見本の JSON と同じ形。
///
/// 後から項目を足すときは `Optional` にする。前の見本には書かれていないので、`nil` と比べることになる。
struct FolderMeaning: Decodable, Equatable {
    struct Balance: Decodable, Equatable {
        var deducted: Int
        var notDeducted: Int
        var remaining: Int
        /// 不完全なら `true`、そうでなければ `nil`
        var isIncomplete: Bool?
    }

    struct Stage: Decodable, Equatable {
        var flow: String?
        var name: String
        var branch: String?
        var deducts: Bool
        var next: [String]
    }

    struct Memo: Decodable, Equatable {
        /// 項目の名前と値
        var items: [[String]]
        var body: String
    }

    struct Case: Decodable, Equatable {
        var flow: String?
        var stage: String
        var folder: String
        var date: String?
        var title: String
        var foreign: String?
        var amount: String?
        var labels: [String]
        var memo: Memo?

        var yen: Int {
            (amount ?? "").split(separator: "+").reduce(0) { $0 + (Int($1.filter(\.isASCII)) ?? 0) }
        }

        /// docs/folder-format.md の標準の形
        var standardFolder: String {
            let label = labels.map { "#\($0)" }.joined(separator: " ")
            return [date, title, foreign, amount, label.isEmpty ? nil : label].compactMap(\.self)
                .joined(separator: "_")
        }
    }

    struct Budget: Decodable, Equatable {
        var period: String?
        var name: String
        var amount: String?
        var balance: Balance?
        /// メモに書いた日付の、名前と日付。早い順。無ければ `nil`
        var dates: [[String]]?
        /// メモに書いた色。`#2C8EFE` の形。無ければ `nil`
        var color: String?
        /// 支出の種別の一覧。どの予算でも使う一覧と同じなら `nil`
        var kinds: [String]?
        var stages: [Stage]
        var cases: [Case]
    }

    var budgets: [Budget]
    var excluded: [String]
    /// 「確認が必要」の件数。無ければ `nil`
    var reviews: Int?
    /// 読めていないフォルダの数。無ければ `nil`
    var unread: Int?
    /// ルートのメモに書いた、どの予算でも使う支出の種別の一覧。標準の一覧なら `nil`
    var commonKinds: [String]?
    /// ルートのメモで種別に選んだ色。どの予算の一覧にも無い種別は入れない。無ければ `nil`
    var kindColors: [String: String]?

    /// 画面に並べる順は変わってよいので、そろえてから比べる。段階の順は意味なので変えない
    var sorted: FolderMeaning {
        var result = self
        result.excluded.sort()
        result.budgets.sort { ($0.period ?? "", $0.name) < ($1.period ?? "", $1.name) }
        for index in result.budgets.indices {
            result.budgets[index].cases.sort {
                ($0.flow ?? "", $0.stage, $0.folder) < ($1.flow ?? "", $1.stage, $1.folder)
            }
            let flows = Dictionary(grouping: result.budgets[index].stages) { $0.flow ?? "" }
            result.budgets[index].stages = flows.sorted { $0.key < $1.key }.flatMap(\.value)
        }
        return result
    }
}

extension FolderMeaning.Budget {
    /// 取引と段階から、残額を計算し直す
    mutating func recount() {
        guard let amount else {
            balance = nil
            return
        }
        let deducting = Set(stages.filter(\.deducts).map { [$0.flow, $0.name] })
        var deducted = 0
        var notDeducted = 0
        for item in cases {
            if deducting.contains([item.flow, item.stage]) {
                deducted += item.yen
            } else {
                notDeducted += item.yen
            }
        }
        let budget = Int(amount.filter(\.isASCII)) ?? 0
        balance = FolderMeaning.Balance(
            deducted: deducted, notDeducted: notDeducted, remaining: budget - deducted)
    }
}

extension FolderMeaning {
    /// 取引や段階を変えた後の意味
    var recounted: FolderMeaning {
        var result = self
        for index in result.budgets.indices { result.budgets[index].recount() }
        return result
    }

    /// 対象外のものを、場所ではなく名前だけにする。上のフォルダが改名されるときに使う
    var withExcludedNames: FolderMeaning {
        var result = self
        result.excluded = excluded.map { String($0.split(separator: "/").last ?? "") }
        return result
    }
}

extension FolderMeaning.Memo {
    init(text: String) {
        let memo = BudgetBridgeCore.Memo(text: text)
        items = memo.lines.compactMap { line in line.name.map { [$0, line.value] } }
        body = memo.body
    }
}

extension FolderMeaning {
    /// アプリが読み取った結果
    @MainActor init(_ store: LedgerStore) throws {
        let ledger = try #require(store.ledger)
        let common = ExpenseKinds(memos: [ledger.rootMemo])
        commonKinds = common == .standard ? nil : common?.names
        budgets = try ledger.budgets.map { budget in
            var seen: Set<String?> = []
            let dates = ledger.schedule(of: budget).entries.map { [$0.label, $0.date.text] }
            let kinds = ledger.expenseKinds(of: budget.path)
            let flows = budget.stages.map(\.flow).filter { seen.insert($0).inserted }
            return Budget(
                period: budget.period, name: budget.name, amount: budget.amount?.text,
                balance: ledger.balance(of: budget).map {
                    Balance(
                        deducted: $0.deducted, notDeducted: $0.notDeducted, remaining: $0.remaining,
                        isIncomplete: $0.isIncomplete ? true : nil)
                },
                dates: dates.isEmpty ? nil : dates, color: ledger.budgetColors[budget.path]?.code,
                kinds: kinds == common ? nil : kinds?.names,
                stages: flows.flatMap { flow in
                    let stages = budget.stages(inFlow: flow).map(\.stage)
                    return stages.map { stage in
                        Stage(
                            flow: flow, name: stage.name, branch: stage.branch.map(String.init),
                            deducts: stage.deducts, next: StageOrder(stages).next(after: stage).map(\.name))
                    }
                },
                cases: try budget.cases.map { item in
                    var memo: Memo?
                    if case .text(let text) = try FolderScanner.memo(in: try #require(store.urls[item.path]))
                    {
                        memo = Memo(text: text)
                    }
                    return Case(
                        flow: item.flow, stage: item.stage.name, folder: item.path.name ?? "",
                        date: item.name.date?.text, title: item.name.title,
                        foreign: item.name.foreignAmount?.text, amount: item.name.amount?.text,
                        labels: item.name.labels, memo: memo)
                })
        }
        excluded = ledger.excluded.map { $0.components.joined(separator: "/") }
        reviews = ledger.reviews.isEmpty ? nil : ledger.reviews.count
        unread = ledger.unread.isEmpty ? nil : ledger.unread.count
        let kinds = Set(ledger.budgets.flatMap { ledger.expenseKinds(of: $0.path)?.names ?? [] })
        let colors = kinds.reduce(into: [:]) { $0[$1] = ledger.kindColors[$1]?.code }
        kindColors = colors.isEmpty ? nil : colors
    }
}
