import BudgetBridgeCore
import SwiftUI

/// 案件の `メモ.txt` を読み書きする欄
struct MemoSection: View {
    @Environment(LedgerStore.self) private var store
    let edit: CaseEdit
    @State private var newItem = ""

    var body: some View {
        Section("メモ") {
            switch edit.memo {
            case .loading: ProgressView().controlSize(.small)
            case .failed(let reason):
                Text("メモを読めません: \(reason)").foregroundStyle(.secondary)
            case .readOnly(let guess):
                if let guess { Text(guess).textSelection(.enabled) }
                Label("UTF-8 のテキストではないので、ここでは直せません", systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            case .editing(let memo):
                if let conflict = memo.conflict { choice(conflict) }
                items(memo.draft)
                TextEditor(text: body(memo.draft))
                    .font(.body).frame(minHeight: 90)
                    .accessibilityLabel("メモの文章")
                if memo.isDirty { buttons(memo) }
            }
        }
    }

    @ViewBuilder private func items(_ draft: Memo) -> some View {
        ForEach(Array(draft.lines.enumerated()), id: \.offset) { index, line in
            if let name = line.name {
                TextField(name, text: value(draft, at: index))
                    .contextMenu { Button("「\(name)」を消す") { change { $0.draft.removeItem(at: index) } } }
            } else {
                // 項目として読めない行は、そのまま残す
                Text(line.value).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        HStack {
            TextField("項目を足す", text: $newItem, prompt: Text("例: 購入先")).onSubmit(addItem)
            Button("足す", action: addItem).disabled(!canAdd(draft))
        }
    }

    private func buttons(_ memo: MemoEdit) -> some View {
        HStack {
            if memo.isSaving { ProgressView().controlSize(.small) }
            Spacer()
            Button("元に戻す") { change { $0.discardDraft() } }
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
            Text(text.isEmpty ? "(空)" : text).textSelection(.enabled)
        } else {
            Label("編集中に、ほかでメモのファイルが無くなりました。下の入力は残してあります", systemImage: "person.2.fill")
                .foregroundStyle(.red)
        }
        HStack {
            Button("入力を捨てる") { change { $0.discardDraft() } }
            Spacer()
            Button("入力した内容で続ける") { change { $0.keepDraft() } }
        }
    }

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

    private func value(_ drawn: Memo, at index: Int) -> Binding<String> {
        Binding(
            get: {
                let lines = current(drawn).lines
                return lines.indices.contains(index) ? lines[index].value : ""
            },
            set: { value in change { $0.draft.setValue(value, at: index) } })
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
