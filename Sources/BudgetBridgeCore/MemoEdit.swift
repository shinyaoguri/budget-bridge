import Foundation

/// ディスクにあるメモの読み取り結果
public enum MemoFile: Hashable, Sendable {
    case missing
    case text(String)
    /// UTF-8 で読めない。書き換えると壊すので、見せるだけにする
    ///
    /// - Parameter guess: ほかの文字コードとして読めた文
    case unsupported(guess: String?)
}

/// 開いている取引のメモ
public enum MemoState: Sendable {
    case loading
    /// 読めなかった理由
    case failed(String)
    case readOnly(guess: String?)
    case editing(MemoEdit)

    /// 読み直した結果に合わせる。保存していない文は消さない
    public mutating func follow(_ found: MemoFile) {
        let text: String?
        switch found {
        case .missing: text = nil
        case .text(let found): text = found
        case .unsupported(let guess):
            // 入力の途中なら残す。保存しようとしたときに、書き換えられないことが分かる
            if edit?.isDirty != true { self = .readOnly(guess: guess) }
            return
        }
        if var edit {
            edit.follow(text)
            self = .editing(edit)
        } else {
            self = .editing(MemoEdit(text: text))
        }
    }

    /// 読み直せなかった。前に読めていれば、それを残す
    public mutating func fail(_ reason: String) {
        if edit == nil { self = .failed(reason) }
    }

    public var edit: MemoEdit? {
        get { if case .editing(let edit) = self { edit } else { nil } }
        set { if let newValue { self = .editing(newValue) } }
    }
}

/// メモの編集の途中
public struct MemoEdit: Sendable {
    /// ほかで書き換えられた後の、今の中身
    public struct Conflict: Hashable, Sendable {
        /// ファイルが無くなっていれば `nil`
        public let text: String?
    }

    /// 項目の名前を打っている途中。名前にできない文字も、打っている間は欄に残す
    public struct Renaming: Hashable, Sendable {
        public let index: Int
        /// 打ち始める前の名前
        public let original: String
        public fileprivate(set) var text: String
        /// 打った文字を名前にできたか。できない間は、元の名前のままにする
        public fileprivate(set) var isAccepted = true
    }

    private struct Removal {
        let line: Memo.Line
        let index: Int
        let before: Memo
        let after: Memo
    }

    /// 直し始めたときのファイルの中身。ファイルが無ければ `nil`
    public private(set) var base: String?
    public var draft: Memo {
        didSet {
            guard draft.lines.count != oldValue.lines.count else { return }
            layout = UUID()
            renaming = nil
        }
    }
    /// 項目の並びが変わるたびに変わる。前の並びの欄に打った文字が遅れて届いても、別の項目に入れないようにする
    public private(set) var layout = UUID()
    /// 名前を打っている途中の項目
    public private(set) var renaming: Renaming?
    /// 消した項目。後のものから戻す
    private var removals: [Removal] = []
    /// 編集中に、ほかで書き換えられた。どちらで続けるかを人が選ぶまで保存しない
    public private(set) var conflict: Conflict?
    public var isSaving = false

    public init(text: String?) {
        base = text
        draft = Memo(text: text ?? "")
    }

    public var isDirty: Bool { !Self.isSame(draft.text, base ?? "") }

    /// 保存する文。まだ保存できなければ `nil`
    public var textToSave: String? { isDirty && !isSaving && conflict == nil ? draft.text : nil }

    /// ファイルにある請求書番号
    public var savedInvoiceNumber: String { Memo(text: base ?? "").invoiceNumber }

    /// 請求書番号を変える。ファイルに無い項目を空にしたら、項目を足す前に戻す
    public mutating func setInvoiceNumber(_ number: String) {
        let name = Memo.invoiceNumberName
        let saved = Memo(text: base ?? "")
        guard number.isEmpty, !saved.lines.contains(where: { $0.name == name }) else {
            draft.setValue(number, named: name)
            return
        }
        guard let index = draft.lines.firstIndex(where: { $0.name == name }) else { return }
        draft.removeItem(at: index)
        // 項目を足すときに補った改行だけが残っていれば、それも戻す
        var untouched = saved
        untouched.setValue("", named: name)
        if let index = untouched.lines.firstIndex(where: { $0.name == name }) {
            untouched.removeItem(at: index)
        }
        if Self.isSame(draft.text, untouched.text) { draft = saved }
    }

    /// 読み直した中身に合わせる
    public mutating func follow(_ found: String?) {
        if Self.isSame(found, base) {
            conflict = nil
        } else if !isDirty || Self.isSame(draft.text, found ?? "") {
            replace(with: MemoEdit(text: found))
        } else {
            conflict = Conflict(text: found)
        }
    }

    /// この文を保存し終えた。保存している間に打たれた続きは残す
    public mutating func saved(_ text: String) {
        var next = MemoEdit(text: text)
        if !Self.isSame(draft.text, text) { next.draft = draft }
        next.removals = removals
        replace(with: next)
    }

    /// 並びが同じなら、打っている欄をそのまま使う
    private mutating func replace(with next: MemoEdit) {
        let (layout, renaming) = (layout, renaming)
        let isSameLayout = draft.lines.map(\.name) == next.draft.lines.map(\.name)
        self = next
        if isSameLayout { (self.layout, self.renaming) = (layout, renaming) }
    }

    /// ほかで書かれた文を見たうえで、自分の入力で上書きすることにする
    public mutating func keepDraft() {
        guard let conflict else { return }
        base = conflict.text
        self.conflict = nil
    }

    /// 入力を捨てて、今のファイルの中身に戻す
    public mutating func discardDraft() { self = MemoEdit(text: conflict.map(\.text) ?? base) }

    // MARK: 項目を消す・直す

    /// 欄に出す項目の名前。打っている途中なら、その文字
    public func nameText(at index: Int) -> String {
        if let renaming, renaming.index == index { return renaming.text }
        return draft.lines.indices.contains(index) ? draft.lines[index].name ?? "" : ""
    }

    /// 項目の名前を打つ。名前にできない間は、打ち始める前の名前にしておく
    public mutating func typeName(_ text: String, at index: Int) {
        guard draft.lines.indices.contains(index), let name = draft.lines[index].name else { return }
        var typed = Renaming(index: index, original: name, text: text)
        if let renaming, renaming.index == index {
            typed = renaming
            typed.text = text
        } else if text == name {
            // 欄に入っただけでも、同じ名前が届く
            return
        }
        typed.isAccepted = draft.setName(text.trimmingCharacters(in: .whitespacesAndNewlines), at: index)
        if !typed.isAccepted { draft.setName(typed.original, at: index) }
        renaming = typed
    }

    /// 名前を打ち終えた。名前にできない文字は残さない
    public mutating func finishNaming() { renaming = nil }

    /// 項目を消す。値があれば、`restoreItem` で戻せる
    public mutating func removeItem(at index: Int) {
        guard draft.lines.indices.contains(index), draft.lines[index].name != nil else { return }
        let (line, before) = (draft.lines[index], draft)
        draft.removeItem(at: index)
        guard !line.value.allSatisfy(\.isWhitespace) else { return }
        removals.append(Removal(line: line, index: index, before: before, after: draft))
    }

    /// 次に `restoreItem` で戻る項目
    public var removedItem: Memo.Line? { removals.last?.line }

    /// 最後に消した項目を戻す。消した後の、ほかの入力は残す
    public mutating func restoreItem() {
        guard let removal = removals.popLast() else { return }
        if Self.isSame(draft.text, removal.after.text) {
            draft = removal.before
        } else {
            draft.restoreItem(removal.line, at: removal.index)
        }
    }

    /// `==` は、文字の表し方が違うだけの文を同じとみなす。上書きしてよいかを決めるので、バイトで比べる
    private static func isSame(_ lhs: String?, _ rhs: String?) -> Bool {
        lhs.map { Array($0.utf8) } == rhs.map { Array($0.utf8) }
    }
}
