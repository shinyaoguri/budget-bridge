import BudgetBridgeCore
import SwiftUI

/// 段階を上から順に並べるリスト。番号は見せず、並べた順にアプリが付ける
struct StageList: View {
    @Binding var stages: [NewStage]
    /// フォーム全体を送る
    let scroller: ScrollViewProxy
    /// 残額から引くか。人が選んでいなければ、まねた予算などから決まる
    let deducts: (NewStage) -> Bool
    /// 足したばかりで、すぐに名前を打てるようにする行
    @State private var added: NewStage.ID?

    var body: some View {
        List {
            ForEach($stages) { $stage in
                row($stage)
            }
            .onMove { stages.move(fromOffsets: $0, toOffset: $1) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // 中ではスクロールさせず、全部の行を見せる。隠れた行は作られず、足しても名前を打ち始められない
        .environment(\.defaultMinListRowHeight, Self.rowHeight)
        .frame(height: CGFloat(max(stages.count, 1)) * Self.rowHeight)
        Button("段階を足す", systemImage: "plus") {
            let stage = NewStage()
            stages.append(stage)
            added = stage.id
        }
        .buttonStyle(.borderless)
        .id(Self.addButton)
        // 足した行の分だけ下がるので、続けて押せるように見せる
        .onChange(of: stages.count) { old, new in
            if new > old { Task { scroller.scrollTo(Self.addButton) } }
        }
    }

    private static let rowHeight: CGFloat = 24
    private static let addButton = "addStage"

    private func row(_ stage: Binding<NewStage>) -> some View {
        let name = stage.wrappedValue.name
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                .help("ドラッグして並べ替える")
                .accessibilityHidden(true)
            StageNameField(name: stage.name, id: stage.wrappedValue.id, added: $added)
            BranchMenu(name: name, branch: stage.branch, used: Set(stages.compactMap(\.branch)))
            Button("\(name)を消す", systemImage: "minus.circle") { remove(stage.wrappedValue) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("この段階を消す")
            Toggle("\(name)を残額から引く", isOn: isDeducted(stage)).labelsHidden().toggleStyle(.checkbox)
                .help("この段階の案件を、残額から引く")
        }
        .listRowBackground(stage.wrappedValue.branch.map { BranchMark.color(of: $0).opacity(0.12) })
        .contextMenu {
            Button("上へ") { shift(stage.wrappedValue, by: -1) }.disabled(
                stages.first?.id == stage.wrappedValue.id)
            Button("下へ") { shift(stage.wrappedValue, by: 1) }.disabled(
                stages.last?.id == stage.wrappedValue.id)
        }
        // ドラッグできないときの並べ替え
        .accessibilityAction(named: "上へ") { shift(stage.wrappedValue, by: -1) }
        .accessibilityAction(named: "下へ") { shift(stage.wrappedValue, by: 1) }
    }

    private func isDeducted(_ stage: Binding<NewStage>) -> Binding<Bool> {
        Binding {
            deducts(stage.wrappedValue)
        } set: {
            stage.wrappedValue.deducts = $0
        }
    }

    private func remove(_ stage: NewStage) { stages.removeAll { $0.id == stage.id } }

    private func shift(_ stage: NewStage, by offset: Int) {
        guard let index = stages.firstIndex(where: { $0.id == stage.id }),
            stages.indices.contains(index + offset)
        else { return }
        stages.swapAt(index, index + offset)
    }
}

/// 段階の枝を選ぶメニュー
private struct BranchMenu: View {
    let name: String
    @Binding var branch: Character?
    /// ほかの段階も含めて、すでに使っている枝
    let used: Set<Character>

    var body: some View {
        Menu {
            Picker("枝", selection: $branch) {
                Text("― (どの案件も通る)").tag(Character?.none)
                ForEach(used.union("abcd").sorted(), id: \.self) { letter in
                    Label(BranchMark.name(of: letter), systemImage: BranchMark.symbol(of: letter))
                        .tag(Optional(letter))
                }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            if let branch { BranchMark(branch: branch) } else { Text("―").foregroundStyle(.tertiary) }
        }
        // borderless では、印の色が消える
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(width: 24)
        .help("手続きが分かれるときに、どの枝の段階かを選ぶ")
        .accessibilityLabel("\(name)の枝")
        .accessibilityValue(branch.map(BranchMark.name) ?? "どの案件も通る")
    }
}

private struct StageNameField: View {
    @Binding var name: String
    let id: NewStage.ID
    @Binding var added: NewStage.ID?
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("段階の名前", text: $name, prompt: Text("段階の名前"))
            .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.leading)
            .focused($isFocused)
            // リストの行は後から作られるので、足した側からは移せない
            .task {
                guard added == id else { return }
                isFocused = true
                added = nil
            }
    }
}
