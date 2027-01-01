import BudgetBridgeCore
import SwiftUI

/// 取引の `メモ.txt` を読み書きする欄
struct MemoSection: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let edit: CaseEdit
    @State private var newItem = ""
    /// 名前を打っている項目の位置
    @FocusState private var named: Int?

    var body: some View {
        Section("メモ") {
            switch edit.memo {
            case .loading: ProgressView().controlSize(.small)
            case .failed(let reason):
                Text("メモを読めません: \(reason)").foregroundStyle(.secondary)
            case .readOnly(let guess):
                if let guess { Text(amounts.hiding(in: guess)).textSelection(.enabled) }
                Label("UTF-8 のテキストではないので、ここでは直せません", systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            case .editing(let memo):
                if let conflict = memo.conflict { choice(conflict) }
                invoiceNumber(memo.draft)
                items(memo)
                ConcealedField(shown: amounts.hiding(in: memo.draft.body), of: memo.draft.body) {
                    TextEditor(text: body(memo.draft))
                        .font(.body).frame(minHeight: 90)
                        // 既定の白い地は、周りの欄から浮く
                        .scrollContentBackground(.hidden)
                        .padding(6).background(Look.well, in: .rect(cornerRadius: Look.controlRadius))
                        .accessibilityLabel("メモの文章")
                }
                if memo.isDirty { buttons(memo) }
            }
        }
    }

    /// 項目がまだ無くても、いつも出す
    @ViewBuilder private func invoiceNumber(_ drawn: Memo) -> some View {
        TextField(
            Memo.invoiceNumberName,
            text: Binding(
                get: { current(drawn).invoiceNumber },
                set: { number in
                    // 欄に入っただけで同じ値が届いても、項目を足さない
                    change { if $0.draft.invoiceNumber != number { $0.setInvoiceNumber(number) } }
                }))
        CandidateButtons(
            label: "書類では", candidates: edit.offers.invoiceNumbers, title: \.self,
            isCurrent: { $0 == drawn.invoiceNumber },
            choose: { number in store.updateEdit(edit.id) { $0.choose(.invoiceNumber(number)) } })
    }

    @ViewBuilder private func items(_ memo: MemoEdit) -> some View {
        let draft = memo.draft
        let shown = draft.lines.firstIndex { $0.name == Memo.invoiceNumberName }
        let rows = draft.lines.indices.map { Row(layout: memo.layout, index: $0) }
        ForEach(rows, id: \.self) { row in
            let (index, line) = (row.index, draft.lines[row.index])
            if index == shown, memo.renaming?.index != index {
                // 上の欄に出している
                EmptyView()
            } else if let name = line.name {
                item(name, at: index, in: memo)
            } else {
                // 項目として読めない行は、そのまま残す
                Text(amounts.hiding(in: line.value)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        if let removed = memo.removedItem {
            HStack {
                Text("「\(removed.name ?? ""): \(amounts.hiding(in: removed.value))」を消しました")
                    .lineLimit(2).foregroundStyle(.secondary)
                Spacer()
                Button("戻す") { change { $0.restoreItem() } }.help("消した項目を戻す")
            }
        }
        HStack {
            TextField("項目を足す", text: $newItem, prompt: Text("例: 購入先")).onSubmit(addItem)
            Button("足す", action: addItem).disabled(!canAdd(draft))
        }
        .onChange(of: named) { change { $0.finishNaming() } }
    }

    /// 並びが変わったら、欄を作り直す。前の項目に打った文字を、同じ位置に来た別の項目へ持ち越さない
    private struct Row: Hashable {
        let layout: UUID
        let index: Int
    }

    private func item(_ name: String, at index: Int, in memo: MemoEdit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("項目の名前", text: self.name(memo, at: index))
                    .labelsHidden().multilineTextAlignment(.leading).frame(width: 100)
                    .focused($named, equals: index)
                    .onSubmit { change { $0.finishNaming() } }
                    .help("クリックすると、項目の名前を直せます")
                let text = memo.draft.lines[index].value
                ConcealedField(shown: amounts.hiding(in: text), of: text, alignment: .trailing) {
                    TextField(name, text: value(memo, at: index), prompt: Text("値"))
                        .labelsHidden().multilineTextAlignment(.trailing)
                }
                Button("「\(name)」を消す", systemImage: "minus.circle") {
                    change { if $0.layout == memo.layout { $0.removeItem(at: index) } }
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("この項目を消す")
            }
            if let renaming = memo.renaming, renaming.index == index, !renaming.isAccepted {
                Text("空の名前、数字だけの名前、「:」を含む名前にはできません。「\(renaming.original)」のままにします")
                    .font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func buttons(_ memo: MemoEdit) -> some View {
        HStack {
            if memo.isSaving { ProgressView().controlSize(.small) }
            Spacer()
            Button("元に戻す", action: discard)
                .disabled(memo.isSaving || memo.conflict != nil)
            Button("メモを保存") { Task { await store.saveMemo() } }
                .keyboardShortcut("s")
                .disabled(memo.textToSave == nil || edit.isSaving || edit.isMissing)
        }
    }

    /// 編集中に、ほかで書き換えられたとき
    @ViewBuilder private func choice(_ conflict: MemoEdit.Conflict) -> some View {
        if let text = conflict.text {
            Label("編集中に、ほかで次の内容に書き換えられました。下の入力は残してあります", systemImage: "person.2.fill")
                .foregroundStyle(.red)
            Text(text.isEmpty ? "(空)" : amounts.hiding(in: text)).textSelection(.enabled)
        } else {
            Label("編集中に、ほかでメモのファイルが無くなりました。下の入力は残してあります", systemImage: "person.2.fill")
                .foregroundStyle(.red)
        }
        HStack {
            Button("入力を捨てる", action: discard)
            Spacer()
            Button("入力した内容で続ける") { change { $0.keepDraft() } }
        }
    }

    private func discard() { store.updateEdit(edit.id) { $0.discardMemo() } }

    private func change(_ body: (inout MemoEdit) -> Void) {
        store.updateEdit(edit.id) { edit in
            guard var memo = edit.memo.edit else { return }
            body(&memo)
            edit.memo.edit = memo
        }
    }

    /// 続けて打たれたときに前の入力を失わないよう、描いた時点ではなく今の内容を読む
    private func current(_ drawn: Memo) -> Memo {
        store.edit.flatMap { $0.id == edit.id ? $0.memo.edit?.draft : nil } ?? drawn
    }

    /// 項目の欄に出す内容。並びが変わっていれば、描いたときのもの
    private func current(_ drawn: MemoEdit) -> MemoEdit {
        guard let now = store.edit, now.id == edit.id, let memo = now.memo.edit, memo.layout == drawn.layout
        else { return drawn }
        return memo
    }

    private func name(_ drawn: MemoEdit, at index: Int) -> Binding<String> {
        Binding(
            get: { current(drawn).nameText(at: index) },
            set: { text in change { if $0.layout == drawn.layout { $0.typeName(text, at: index) } } })
    }

    private func value(_ drawn: MemoEdit, at index: Int) -> Binding<String> {
        Binding(
            get: {
                let lines = current(drawn).draft.lines
                return lines.indices.contains(index) ? lines[index].value : ""
            },
            set: { value in
                change { if $0.layout == drawn.layout { $0.draft.setValue(value, at: index) } }
            })
    }

    private func body(_ drawn: Memo) -> Binding<String> {
        Binding(get: { current(drawn).body }, set: { value in change { $0.draft.body = value } })
    }

    private func canAdd(_ draft: Memo) -> Bool {
        var draft = draft
        return draft.addItem(named: newItem)
    }

    private func addItem() {
        var isAdded = false
        change { isAdded = $0.draft.addItem(named: newItem) }
        if isAdded { newItem = "" }
    }
}
