/// ディスクにあるメモの読み取り結果
public enum MemoFile: Hashable, Sendable {
    case missing
    case text(String)
    /// UTF-8 で読めない。書き換えると壊すので、見せるだけにする
    ///
    /// - Parameter guess: ほかの文字コードとして読めた文
    case unsupported(guess: String?)
}

/// 開いている案件のメモ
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

    /// 直し始めたときのファイルの中身。ファイルが無ければ `nil`
    public private(set) var base: String?
    public var draft: Memo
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
            self = MemoEdit(text: found)
        } else {
            conflict = Conflict(text: found)
        }
    }

    /// この文を保存し終えた。保存している間に打たれた続きは残す
    public mutating func saved(_ text: String) {
        let rest = Self.isSame(draft.text, text) ? nil : draft
        self = MemoEdit(text: text)
        if let rest { draft = rest }
    }

    /// ほかで書かれた文を見たうえで、自分の入力で上書きすることにする
    public mutating func keepDraft() {
        guard let conflict else { return }
        base = conflict.text
        self.conflict = nil
    }

    /// 入力を捨てて、今のファイルの中身に戻す
    public mutating func discardDraft() { self = MemoEdit(text: conflict.map(\.text) ?? base) }

    /// `==` は、文字の表し方が違うだけの文を同じとみなす。上書きしてよいかを決めるので、バイトで比べる
    private static func isSame(_ lhs: String?, _ rhs: String?) -> Bool {
        lhs.map { Array($0.utf8) } == rhs.map { Array($0.utf8) }
    }
}
