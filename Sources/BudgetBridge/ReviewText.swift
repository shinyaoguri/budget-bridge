import BudgetBridgeCore
import BudgetBridgeFiles

extension Review.Reason {
    /// 何を確かめればよいか
    var message: String {
        switch self {
        case .name(let issue): issue.message
        case .duplicateName: "同じ名前の案件がほかにもあります"
        case .caseOutsideStage: "段階のフォルダに入っていません"
        case .stageWithoutNumber: "段階らしいフォルダですが、2 桁の番号で始まっていません"
        case .singleStage: "段階が 1 つしかなく、段階の並びか決められません"
        case .looseDocument: "書類が、案件のフォルダに入っていません"
        case .unclosedStageMark:
            "かっこの片方が欠けています。残額に入れないなら名前の全体を囲み、入れるなら外してください。今は残額から引いています"
        case .caseInsideCase: "案件の中に、別の案件らしいフォルダがあります。中の案件は、一覧にも残額にも入っていません"
        case .caseReadAsStage(let name):
            "案件だった「\(name)」が、段階として読まれています。案件に戻すなら、フォルダの名前を元に戻して、段階の中へ移してください"
        case .similarStage(let name):
            "隣の段階「\(name)」と、よく似た名前です。書き間違いなら、中の案件を移して 1 つにしてください"
        }
    }
}

extension NameIssue {
    var message: String {
        switch self {
        case .missingTitle: "件名がありません"
        case .impossibleDate(let text): "「\(text)」は暦に無い日付です"
        case .multipleAmounts(let amounts):
            "円の金額が 2 つ以上あります (\(amounts.map { AmountDisplay.shown.text($0) }.joined(separator: "、")))"
        case .multipleForeignAmounts(let amounts):
            "外貨の金額が 2 つ以上あります (\(amounts.map(\.text).joined(separator: "、")))"
        case .unclearAmount(let text): "「\(text)」が金額か決められません。金額なら「円」を付けてください"
        case .possibleCopy: "複製されたまま残っているかもしれません"
        case .reserved(let text):
            "「\(text)」の始まりの「\(text.prefix(1))」は、将来の項目のために空けてある記号です。ほかの文字で始めてください"
        }
    }
}

extension LedgerFormat {
    /// 中を出せないか、変えられない理由。読み書きできるなら `nil`
    var message: String? {
        switch self {
        case .supported: nil
        case .newer(let number):
            "このフォルダは、新しい版のアプリの形式 (\(number)) で書かれています。残額を間違えたり、書き込んで壊したりしないように、中を出さず、何も変えません。アプリを更新してください"
        case .unreadable:
            "「\(Self.fileName)」の「形式」を読み取れないので、フォルダを変えません。「形式: \(Self.current)」のように、番号だけを書いた行を、ファイルの先頭に置いてください"
        case .unread: "「\(Self.fileName)」をまだ読めていないので、フォルダを変えません。接続を確かめてください"
        }
    }
}

extension Review.Reason {
    /// 管理の対象にしないことで片付くか。書類や予算そのものについての知らせでは出さない
    var allowsExclusion: Bool {
        switch self {
        case .name, .caseOutsideStage, .stageWithoutNumber, .singleStage, .caseInsideCase: true
        case .duplicateName, .looseDocument, .unclosedStageMark, .caseReadAsStage, .similarStage: false
        }
    }
}

extension Ledger {
    /// 残額に数えられなかった理由
    func uncountedReason(at path: FolderPath) -> String {
        if unread.contains(path) { return "まだ中を読めていません (未取得)" }
        let reasons = reviews.filter { $0.path == path }.map(\.reason.message)
        return reasons.isEmpty ? "円の金額がありません" : reasons.joined(separator: "。")
    }
}

extension KindSpending.Group {
    var name: String {
        switch self {
        case .kind(let name): name
        case .several: "種別が 2 つ以上"
        case .none: "種別なし"
        }
    }
}

extension KindSpending {
    /// 棒を種別で塗り分けられるか
    var isDivisible: Bool { rows.contains { share(of: $0) != nil } }

    /// 引いた額のうちの割合。少しでも使っていれば、0% とは書かない
    func shareText(of row: Row) -> String? {
        share(of: row).map { share in
            share > 0 && share < 0.01 ? "1% 未満" : "\(Int((share * 100).rounded()))%"
        }
    }

    func text(of row: Row, _ amounts: AmountDisplay) -> String {
        "\(row.group.name) \(amounts.text(row.yen))" + (shareText(of: row).map { " (\($0))" } ?? "")
    }
}

extension DocumentFacts.DatedLabel {
    /// 何の日付かを添える
    var display: String { [date.text, label].compactMap(\.self).joined(separator: " ") }
}

extension CaseTotal {
    func text(_ amounts: AmountDisplay) -> String { amounts.text(yen, isApproximate: isApproximate) }

    /// 足していない案件があることの断り。黙って除くと、合計が正しいように見える
    var uncountedNote: String? { uncounted == 0 ? nil : "ほか \(uncounted) 件は含まない" }

    /// 読み上げ用
    func spoken(_ amounts: AmountDisplay) -> String {
        ["小計 " + text(amounts), uncountedNote].compactMap(\.self).joined(separator: "、")
    }
}

extension PeriodGroup {
    /// 合計をそのまま信じてよくないことの断り
    var totalNotes: [String] {
        [
            total?.incompleteNote,
            budgetsWithoutAmount == 0 ? nil : "金額の無い予算 \(budgetsWithoutAmount) 件は含まない",
        ].compactMap(\.self)
    }

    /// サマリーに出す断り。左の一覧には、検討中の額を出さない
    var summaryNotes: [String] {
        totalNotes + [total?.consideringNote].compactMap(\.self)
    }

    /// 左の一覧の見出しに添える合計。1 つの予算の残りと読まれないように、合計だと書く
    func totalText(_ amounts: AmountDisplay) -> String? {
        total.map { "合計の残り \(amounts.text($0.remaining))" }
    }
}

extension PeriodGroup {
    /// まとまりが省略されていれば、ただの「予算」
    var displayName: String { path.name ?? "予算" }
}

extension Balance {
    /// 引いた割合。残りがあるのに 100%、超えたのに 100% とは書かないよう、100% から離れる側へ丸める
    var usedPercent: String? {
        usedRatio.map { "\(Int(($0 * 100).rounded($0 > 1 ? .up : .down)))%" }
    }

    var usedText: String? { usedPercent.map { "\($0) を引いた" } }

    /// 予算の金額と、そのうち引いた割合
    func usageText(_ amounts: AmountDisplay) -> String {
        [amounts.text(budget), usedText].compactMap(\.self).joined(separator: " の ")
    }

    /// 検討中の額に足していない案件があることの断り
    var consideringNote: String? {
        consideringUncounted == 0 ? nil : "検討中のうち金額の無い \(consideringUncounted) 件は含まない"
    }

    /// 残額をそのまま信じてよくないことと、その理由
    var incompleteNote: String? {
        let reasons = [
            isFormatKnown ? nil : "形式の番号を読めていない",
            uncounted.isEmpty ? nil : "数えていないもの \(uncounted.count) 件",
        ].compactMap(\.self)
        return reasons.isEmpty ? nil : "不完全: " + reasons.joined(separator: "、")
    }

    func breakdown(_ amounts: AmountDisplay) -> String {
        var lines = [
            "予算 \(amounts.text(budget))", "引いた額 \(amounts.text(deducted))",
            "残り \(amounts.text(remaining))",
        ]
        if notDeducted > 0 { lines.append("引いていない額 \(amounts.text(notDeducted))") }
        if considering > 0 { lines.append("そのうち検討中 \(amounts.text(considering))") }
        if let incompleteNote { lines.append(incompleteNote) }
        return lines.joined(separator: "\n")
    }
}

extension UnderwayCase {
    /// 名前にある日付からの日数
    func elapsedText(on today: CalendarDate) -> String {
        guard let date = name.date else { return "日付なし" }
        let days = today.days(since: date)
        return days == 0 ? "今日" : days > 0 ? "\(days) 日" : "\(-days) 日後"
    }

    /// 今の段階と、次に進む段階。分かれるなら、どれも書く
    var stageText: String {
        "\(card.item.stage.name) → \(next.map(\.name).joined(separator: " / "))"
    }
}

extension LocatedCase {
    /// まとまりと予算
    var place: String { [period, budgetName].compactMap(\.self).joined(separator: "・") }
}

extension FoundCase {
    /// 流れがあれば、段階の前に書く
    var stageText: String {
        [card.item.flow, card.item.stage.name].compactMap(\.self).joined(separator: "・")
    }

    func amountText(_ amounts: AmountDisplay) -> String {
        guard let amount = name.amount else { return name.foreignAmount.map { amounts.text($0) } ?? "金額なし" }
        return amounts.text(amount.yen, isApproximate: amount.isApproximate)
    }
}

/// 検索で探せていないもの。無いと決めつけて、同じものを買わないようにする
enum SearchGap {
    static func folders(_ count: Int) -> String? {
        count == 0 ? nil : "\(count) 個のフォルダは、まだ読めていないので探していません"
    }

    static func memos(_ count: Int) -> String? {
        count == 0 ? nil : "\(count) 件のメモは、この Mac に無いか読めないので探していません"
    }
}

extension FiscalYear {
    /// 年度末までの日数。年度の外なら `nil`
    func remainingText(on today: CalendarDate) -> String? {
        span.daysLeft(on: today).map { $0 == 0 ? "今日が年度末" : "年度末まであと \($0) 日" }
    }
}

extension BudgetSchedule {
    /// 次に来る日付までの日数。書いてある終了を過ぎていて、後に何も無ければ、過ぎた日数。
    /// 日付を書いていなければ `nil`。年度末は、まとまりの見出しに出ている
    func nextText(on today: CalendarDate) -> String? {
        let next = next(on: today)
        guard let first = next.first else {
            return daysOverdue(on: today).map { "終了を \($0) 日過ぎています" }
        }
        let days = first.date.days(since: today)
        guard next.map(\.kind) != [.end] else {
            return days == 0
                ? "今日が終了の日" : "\(first.date.shortText(on: today)) まで・あと \(days) 日"
        }
        let labels = next.map(\.label).joined(separator: "・")
        return days == 0 ? "今日が\(labels)" : "\(labels)まであと \(days) 日"
    }

    /// 書いてある日付の 1 つと、過ぎたか
    struct Line: Hashable {
        let text: String
        let isPast: Bool
    }

    /// 書いてある日付のすべて。次に来るものには、あと何日かを添える
    func lines(on today: CalendarDate) -> [Line] {
        let next = next(on: today)
        return entries.map { entry in
            let days = entry.date.days(since: today)
            let left = next.contains(entry) ? days == 0 ? " (今日)" : " (あと \(days) 日)" : ""
            return Line(
                text: "\(entry.date.shortText(on: today)) \(entry.label)\(left)", isPast: entry.date < today)
        }
    }

    /// 読めなかったもの。線や日付が出ない理由になる
    var notes: [String] {
        let reason: String? =
            switch problem {
            case nil: nil
            case .unread: "「\(Memo.fileName)」をまだ読めていないので、期間が分かりません"
            case .unsupported: "「\(Memo.fileName)」が UTF-8 のテキストではないので、期間が分かりません"
            case .undecided(let item): "「\(Memo.fileName)」の「\(item)」の日付を決められないので、期間が分かりません"
            case .reversed: "終了が開始より前なので、期間が分かりません"
            }
        return [reason].compactMap(\.self) + impossible.map { "「\($0)」が、暦に無い日付になっています" }
            + overlooked.map {
                "「\(Memo.fileName)」の「\($0)」を日付として読んでいません。最初の空行より前に「終了: 2027-01-31」のような形で書いてください"
            }
    }
}

extension CalendarDate {
    /// `1/31`。今日から 1 年以上離れていれば、取り違えないように年も書く
    func shortText(on today: CalendarDate) -> String {
        abs(days(since: today)) < 365 ? "\(month)/\(day)" : "\(year)/\(month)/\(day)"
    }
}

extension MoveProblem {
    var message: String {
        switch self {
        case .noStage(let budget, let stage):
            "「\(budget)」に「\(stage)」の段階が無いので、移しませんでした。Finder で段階のフォルダを作ると移せます"
        case .ambiguousStage(let budget, let stage):
            "「\(budget)」に「\(stage)」の段階が 2 つ以上あるので、移しませんでした"
        case .notFound: "案件か移動先が見つからないので、移しませんでした。読み直してください"
        }
    }
}

/// 予算を削除する前の警告
struct BudgetDeletionWarning {
    let title: String
    let message: String

    init(_ budget: Budget, in ledger: Ledger) {
        title = "「\(budget.name)」をゴミ箱に入れますか？"
        let count = ledger.caseCount(in: budget.path)
        let isPartlyUnread = ledger.unread.contains { $0.isInside(budget.path) }
        var lines = [
            count == 0
                ? "予算のフォルダを、中に入っているものごとゴミ箱へ移します。"
                : "予算のフォルダを、中の案件 \(count) 件と、書類やメモなどすべてと一緒に、ゴミ箱へ移します。"
        ]
        if isPartlyUnread { lines.append("まだ読めていないフォルダがあるので、ほかにも案件が入っているかもしれません。") }
        lines.append("⌘Z では戻せません。戻すときは、Finder でゴミ箱から戻します。")
        message = lines.joined(separator: "\n")
    }
}

/// 案件を削除する前の警告
struct CaseDeletionWarning {
    let title: String
    let message: String

    /// - Parameter hasUnsavedInput: この案件の詳細に、保存していない入力があるか
    init(_ card: LocatedCase, in ledger: Ledger, hasUnsavedInput: Bool, _ amounts: AmountDisplay) {
        title = "「\(amounts.hiding(in: card.folderName))」をゴミ箱に入れますか？"
        let place = "\(amounts.hiding(in: card.place))の「\(card.item.stage.name)」"
        var lines = ["\(place)にある案件のフォルダを、中の書類やメモなどすべてと一緒に、ゴミ箱へ移します。"]
        if let effect = ledger.effect(ofDeleting: card) {
            let (returned, remaining) = (amounts.text(effect.returned), amounts.text(effect.remaining))
            let change = "残額から引いている \(returned)が戻り、残りは \(remaining)になります。"
            lines.append(effect.returned == 0 ? "残額は変わりません。" : change)
        }
        if hasUnsavedInput { lines.append("詳細に入力して、まだ保存していない内容も無くなります。") }
        lines.append("⌘Z では戻せません。戻すときは、Finder でゴミ箱から戻します。")
        message = lines.joined(separator: "\n")
    }
}

extension FolderChange.Operation {
    /// できなかったとき、何をしなかったか
    fileprivate var refusal: String {
        switch self {
        case .move: "移しませんでした"
        case .rename: "名前を変えませんでした"
        case .create: "作りませんでした"
        case .createBudget: "予算を作りませんでした"
        case .uncreate, .discardBudget: "作成を取り消しませんでした"
        case .exclude: "対象外にしませんでした"
        case .include: "対象に戻しませんでした"
        case .addDocument: "書類を足しませんでした"
        case .discardDocument, .separate: "取り消しませんでした"
        case .merge: "まとめませんでした"
        case .editBudget: "予算を変えませんでした"
        case .editKinds: "支出の種別を変えませんでした"
        case .editStartingStages: "新しい予算の段階を変えませんでした"
        case .renamePeriod: "まとまりの名前を変えませんでした"
        case .deleteBudget: "予算を削除しませんでした"
        case .deleteCase: "案件を削除しませんでした"
        }
    }

    /// 何を変える操作か。できなかった理由の言い方は、これで決まる
    fileprivate enum Target {
        case movedCase, caseFolder, exclusionMark, newBudget, budgetFolders, deletedBudget
        case newDocument, addedDocument, mergedCases
    }

    fileprivate var target: Target {
        switch self {
        case .move: .movedCase
        case .rename, .create, .uncreate, .deleteCase: .caseFolder
        case .exclude, .include: .exclusionMark
        case .createBudget, .discardBudget: .newBudget
        case .editBudget, .editKinds, .editStartingStages, .renamePeriod: .budgetFolders
        case .deleteBudget: .deletedBudget
        case .addDocument: .newDocument
        case .discardDocument: .addedDocument
        case .merge, .separate: .mergedCases
        }
    }
}

extension FolderChange.Operation.Target {
    fileprivate var nameTaken: String {
        switch self {
        case .movedCase: "移動先に同じ名前の案件がある"
        case .caseFolder, .deletedBudget, .newDocument, .addedDocument: "同じ段階に同じ名前の案件がある"
        case .exclusionMark: "名前を変えた先に同じ名前のものがある"
        case .mergedCases: "同じ名前のものがすでにある"
        case .newBudget, .budgetFolders: "同じ名前のフォルダがある"
        }
    }

    /// 変えるもの
    fileprivate var source: String {
        switch self {
        case .movedCase, .caseFolder, .newDocument: "案件のフォルダ"
        case .exclusionMark: "名前を変えるもの"
        case .newBudget: "作ったフォルダ"
        case .budgetFolders: "変えるフォルダ"
        case .deletedBudget: "予算のフォルダ"
        case .addedDocument: "足した書類"
        case .mergedCases: "案件か、その中のもの"
        }
    }

    /// 行き先のフォルダ。変えるものと区別しなければ `nil`
    fileprivate var destination: String? {
        switch self {
        case .movedCase: "移動先の段階のフォルダ"
        case .caseFolder, .deletedBudget, .newDocument, .addedDocument: "段階のフォルダ"
        case .newBudget: "作る場所のフォルダ"
        case .mergedCases: "案件か段階のフォルダ"
        case .exclusionMark, .budgetFolders: nil
        }
    }

    fileprivate var notEmpty: String {
        switch self {
        case .movedCase, .caseFolder, .exclusionMark, .deletedBudget, .newDocument, .addedDocument:
            "案件のフォルダの中が、作ったときと違う"
        case .newBudget: "作ったフォルダの中が、作ったときと違う"
        case .budgetFolders: "消そうとした段階の中にファイルなどがある"
        case .mergedCases: "案件の中が、ほかで変わった"
        }
    }
}

extension FolderWriteError {
    func message(for operation: FolderChange.Operation) -> String {
        let kept = operation.refusal
        let target = operation.target
        let sourceMissing = "\(target.source)が見つからないので、\(kept)。ほかで動かされたか、改名されたかもしれません"
        return switch self {
        case .nameTaken: "\(target.nameTaken)ので、\(kept)"
        case .sourceMissing: sourceMissing
        case .destinationMissing:
            target.destination.map { "\($0)が見つからないので、\(kept)" } ?? sourceMissing
        case .notPermitted: "変更する権限が無いので、\(kept)"
        case .notDownloaded:
            "\(target == .movedCase ? "移動先" : "フォルダ")を取得できないので、\(kept)。接続を確かめてください"
        case .nameTooLong: "名前が長すぎるので、\(kept)"
        case .notEmpty: "\(target.notEmpty)ので、\(kept)"
        case .document(let name, .changed) where target == .addedDocument:
            "「\(Self.shown(name))」の中身が、足したときと違うので、\(kept)"
        case .document(let name, let problem): "\(problem.message(for: name))。\(kept)"
        case .originalPlaceTaken(let name): "書類を戻す場所に、同じ名前の「\(Self.shown(name))」があるので、\(kept)"
        case .originalPlaceMissing(let name): "「\(Self.shown(name))」を戻す場所のフォルダが見つからないので、\(kept)"
        case .alreadyInside(let name, let existing):
            name == existing
                ? "「\(Self.shown(name))」は、すでに入っているので、足しませんでした"
                : "「\(Self.shown(name))」と同じ中身の書類が「\(Self.shown(existing))」としてすでに入っているので、足しませんでした"
        case .memoChanged where target == .mergedCases:
            "「\(Memo.fileName)」がほかで書き換えられたので、\(kept)"
        case .memoChanged where operation == .editKinds:
            "管理するフォルダか予算の「\(Memo.fileName)」がほかで書き換えられたので、\(kept)。「元に戻す」を押して、やり直してください"
        case .memoChanged where operation == .editStartingStages:
            "管理するフォルダの「\(Memo.fileName)」がほかで書き換えられたので、\(kept)。「元に戻す」を押して、やり直してください"
        case .memoChanged: "予算の「\(Memo.fileName)」がほかで書き換えられたので、\(kept)。閉じて、開き直してください"
        case .leftHalfway where target == .mergedCases:
            "途中でできなくなり、元に戻せませんでした。2 つの案件の中を確かめてください"
        case .leftHalfway: "途中でできなくなり、変えた分を元に戻せませんでした。フォルダの名前を確かめてください"
        case .other(let reason, _): "\(kept): \(reason)"
        }
    }

    /// ディスク上の名前を、画面に出る形にする
    private static func shown(_ name: String) -> String { name.replacingOccurrences(of: ":", with: "/") }
}

extension SourceDocument {
    /// 案件を作ると、元の書類がどうなるか
    static func importNote(for documents: [SourceDocument]) -> String {
        let moving = documents.count(where: \.isMovable)
        if moving == documents.count { return "書類 \(moving) 件を案件へ移します。元の場所からは無くなります" }
        let copies = "写しを入れます。元の書類は変わりません"
        return moving == 0
            ? "書類 \(documents.count) 件の\(copies)"
            : "書類 \(moving) 件を案件へ移し、\(documents.count - moving) 件は\(copies)"
    }

    /// 案件に入れたが、元の場所にも残っていることの知らせ。残っているものが無ければ `nil`
    static func leftBehindMessage(for documents: [SourceDocument]) -> String? {
        let names = documents.filter(\.isLeftBehind).map {
            "「\($0.source.lastPathComponent.replacingOccurrences(of: ":", with: "/"))」"
        }
        return names.isEmpty ? nil : "\(names.joined())は案件に入れましたが、元の場所から片付けられず、両方に残っています"
    }
}

extension DocumentProblem {
    /// - Parameter name: ディスク上の名前
    func message(for name: String) -> String {
        let name = "「\(name.replacingOccurrences(of: ":", with: "/"))」"
        return switch self {
        case .isFolder: "\(name)はフォルダなので、書類として入れられません"
        case .isGoogleFile:
            "\(name)は Google ドキュメントなどの本体を指すだけのファイルなので、書類として入れられません。PDF に書き出してから入れてください"
        case .missing: "元の書類\(name)が見つかりません。動かされたか、消されたかもしれません"
        case .notPermitted: "\(name)を読む権限がありません"
        case .notDownloaded: "\(name)を取得できません。接続を確かめてください"
        case .changed: "元の書類\(name)の中身が、画面で確かめたときと違います"
        case .other(let reason, _): "\(name)を読めません: \(reason)"
        }
    }
}

extension FolderWriteError {
    /// メモを保存できなかった理由
    var memoMessage: String {
        let kept = "メモを保存しませんでした。入力は残してあります"
        return switch self {
        case .sourceMissing, .destinationMissing:
            "案件のフォルダが見つからないので、\(kept)。ほかで動かされたか、改名されたかもしれません"
        case .notPermitted: "変更する権限が無いので、\(kept)"
        case .notDownloaded: "今のメモを取得できないので、\(kept)。接続を確かめてください"
        case .other(let reason, _): "\(kept): \(reason)"
        case .nameTaken, .nameTooLong, .notEmpty, .document, .originalPlaceTaken, .originalPlaceMissing,
            .alreadyInside, .memoChanged, .leftHalfway:
            kept
        }
    }
}

extension NewCaseProblem: InputProblem {
    /// 間違いではなく、まだ入れていないだけか
    var isUnfilled: Bool { [.noBudget, .noStage, .draft(.name(.missingTitle))].contains(self) }

    var showsExample: Bool {
        if case .draft(let problem) = self { problem.showsExample } else { false }
    }

    /// 何をすれば作れるか
    var message: String {
        switch self {
        case .noBudget: "予算を選んでください"
        case .noStage: "段階を選んでください"
        case .draft(let problem): problem.message
        case .nameTaken(let path): "同じ名前の案件が「\(path.parent)」にあります。件名を変えてください"
        }
    }
}

extension BudgetProblem: InputProblem {
    /// 間違いではなく、まだ入れていないだけか
    var isUnfilled: Bool {
        switch self {
        case .missingName, .missingStageName, .missingPeriodName, .missingDate, .missingDateLabel: true
        default: false
        }
    }

    var showsExample: Bool { self == .unreadableAmount }

    /// 何をすれば作れるか
    var message: String {
        switch self {
        case .missingName: "予算の名前を入力してください"
        case .unreadableAmount: "金額は「120万円」や「1200000円」のように入力してください"
        case .repeatedStage(let name): "段階「\(name)」が 2 つあります"
        case .tooFewStages: "段階は 2 つ以上必要です"
        case .tooManyStages: "段階は 90 個までです"
        case .hiddenName: "「.」で始まる名前は使えません。フォルダが隠れてしまいます"
        case .unusableCharacter: "「:」や改行は、フォルダ名に使えません"
        case .nameTaken(let path): "「\(path)」は、すでにあります"
        case .excluded: "「_」で始まる名前は使えません。管理の対象から外す印と読まれます"
        case .misread: "このままでは、入力したとおりの予算として読まれません。まとまりや予算の名前から、金額や番号を外してください"
        case .missingStageName: "段階の名前を入力してください"
        case .missingPeriodName: "まとまりの名前を入力してください"
        case .stageNotEmpty(let name): "段階「\(name)」には案件などが入っているので、消せません"
        case .changedElsewhere: "入力を始めた後に、フォルダがほかで変わりました。入力を取り消して、やり直してください"
        case .tangledNames: "段階の名前を互いに入れ替えることはできません。1 つずつ別の名前に変えてください"
        case .markedStageName(let name):
            "段階「\(name)」のかっこは、残額に入れない印と読まれます。名前からかっこを外し、「残額から引く」のチェックで選んでください"
        case .separatorInStageName(let name):
            "段階「\(name)」には、「、」と「,」を使えません。メモに並べて書くときの区切りと読まれます"
        case .unreadableDate(let name): "「\(name)」の日付は「2027-01-31」のように入力してください"
        case .missingDate(let name): "「\(name)」の日付を入力してください"
        case .missingDateLabel: "日付のラベルを入力してください"
        case .unusableDateLabel(let label):
            "「\(label)」はラベルに使えません。「:」を含むもの、数字だけのもの、「開始」と「終了」は、別の意味に読まれます"
        case .repeatedDateLabel(let label): "「\(label)」は、すでに「\(Memo.fileName)」にあります。別のラベルにしてください"
        case .reversedDates: "終了が開始より前になっています"
        case .unwritableDates:
            "このままでは、入力したとおりの日付として読まれません。予算のフォルダの「\(Memo.fileName)」を直接直してください"
        }
    }
}

/// 案件を、別の案件に重ねて落としたこと
struct CaseOverlap: Equatable {
    let source: LocatedCase
    let target: LocatedCase

    /// 重ねた先の段階。今と同じなら `nil`
    var otherStage: StageName? {
        let stage = StageName(target.item.stage)
        return stage == StageName(source.item.stage) ? nil : stage
    }

    /// まとめると、違う金額が失われるか。金額の無い案件をまとめるだけなら、失うものは無い
    var hasOtherAmount: Bool {
        source.item.name.amount != nil && source.item.name.amount != target.item.name.amount
    }

    func title(_ amounts: AmountDisplay) -> String {
        let (source, target) = (amounts.hiding(in: source.shownTitle), amounts.hiding(in: target.shownTitle))
        let question = "「\(source)」を「\(target)」にまとめますか？"
        return hasOtherAmount ? "金額が違います。" + question : question
    }

    func message(_ amounts: AmountDisplay) -> String {
        let (old, new) = (source.item.name, target.item.name)
        var lines: [String] = []
        if hasOtherAmount {
            let values = [old, new].map { CaseName.MergedField.amount.text(of: $0, amounts) }
            lines.append(
                "まとめる案件: \(values[0])\nまとめる先: \(values[1])\nまとめる先の金額のまま変わりません。違っていれば、まとめた後に直してください。")
        }
        let differing = new.fieldsDiffering(from: old)
        let lost = CaseName.MergedField.allCases.filter {
            $0 != .amount && differing.contains($0) && $0.value(of: old, amounts) != nil
        }
        if !lost.isEmpty {
            let values = lost.map { "\($0.title) \($0.text(of: old, amounts))" }.joined(separator: "、")
            lines.append("まとめる案件の\(values)は引き継ぎません。")
        }
        lines.append("書類とメモを移し、元の案件をゴミ箱へ移します。⌘Z で戻せます。")
        return lines.joined(separator: "\n\n")
    }
}

extension LocatedCase {
    fileprivate var shownTitle: String { item.name.title.isEmpty ? folderName : item.name.title }
}

extension CaseMergeProblem: InputProblem {
    var isUnfilled: Bool { self == .noTarget }

    var message: String {
        switch self {
        case .noTarget: "まとめる先の案件を選んでください"
        case .sourceMissing: "まとめる案件が見つかりません。ほかで動かされたか、改名されたかもしれません"
        }
    }
}

extension CaseName.MergedField {
    var title: String {
        switch self {
        case .date: "日付"
        case .foreignAmount: "外貨"
        case .amount: "金額"
        case .labels: "ラベル"
        }
    }

    /// 案件の、この項目の値
    func text(of name: CaseName, _ amounts: AmountDisplay) -> String { value(of: name, amounts) ?? "なし" }

    fileprivate func value(of name: CaseName, _ amounts: AmountDisplay) -> String? {
        switch self {
        case .date: name.date?.text
        case .foreignAmount: name.foreignAmount.map { amounts.text($0) }
        case .amount: name.amount.map { amounts.text($0) }
        case .labels: name.labels.isEmpty ? nil : name.labels.map { "#\($0)" }.joined(separator: " ")
        }
    }
}

extension CaseDraftProblem {
    /// 文の中の金額が、書き方の例か
    var showsExample: Bool { [.unreadableAmount, .unreadableForeignAmount].contains(self) }

    /// 何を直せば保存できるか
    var message: String {
        switch self {
        case .undecidedCopy: "複製されたものでなければ、「複製ではない」を選んでください"
        case .undecidedAmount: "どの金額にするかを選ぶか、金額を入力してください"
        case .undecidedForeignAmount: "どの外貨にするかを選ぶか、外貨を入力してください"
        case .unreadableDate: "日付は「2026-12-22」のように入力してください"
        case .impossibleDate: "暦に無い日付です"
        case .unreadableAmount: "金額は「12800円」や「15000円+500円」のように入力してください"
        case .unreadableForeignAmount: "外貨は「$120」や「99EUR」のように入力してください"
        case .name(let problem): problem.message
        }
    }
}

extension CaseNameProblem {
    var message: String {
        switch self {
        case .missingTitle: "件名を入力してください"
        case .hiddenTitle: "「.」で始まる件名は使えません。フォルダが隠れて、一覧から消えてしまいます"
        case .unusableCharacter: "「:」や改行は、フォルダ名に使えません"
        case .misread(let reading): Self.explain(reading)
        }
    }

    /// 読み直すとどうなるか
    private static func explain(_ reading: CaseName.Reading) -> String {
        let issues = reading.issues.filter { $0 != .missingTitle }.map(\.message)
        return issues.isEmpty
            ? "このままでは、後で\(reading.name.summary)と読まれてしまいます。件名やラベルを書き換えてください"
            : issues.joined(separator: "。") + "。件名を書き換えると保存できます"
    }
}

extension CaseName {
    /// 読み取った内容を 1 行にしたもの
    fileprivate var summary: String {
        var parts: [String] = []
        if let date { parts.append("日付 \(date.text)") }
        if !title.isEmpty { parts.append("件名「\(title)」") }
        if let foreignAmount { parts.append("外貨 \(foreignAmount.text)") }
        if let amount { parts.append("金額 \(AmountDisplay.shown.text(amount))") }
        if !labels.isEmpty { parts.append(labels.map { "#\($0)" }.joined(separator: " ")) }
        return parts.joined(separator: "、")
    }
}
