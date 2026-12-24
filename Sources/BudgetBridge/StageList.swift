import BudgetBridgeCore
import SwiftUI

/// 段階を上から順に並べるリスト。番号は見せず、並べた順にアプリが付ける
struct StageList: View {
    @Binding var stages: [NewStage]
    let candidates: StageCandidates
    /// フォーム全体を送る
    let scroller: ScrollViewProxy
    /// 中に案件などがあって、消せない段階か
    var isFilled: (NewStage) -> Bool = { _ in false }
    /// 足したばかりで、すぐに名前を打てるようにする行
    @State private var added: NewStage.ID?
    /// ポインタを重ねている候補
    @State private var pointed: StageCandidates.Candidate?
    /// 1 つの画面にリストが 2 つ以上あっても、自分のボタンへ送る
    @State private var addButton = UUID()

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
        ForEach(stages) { stage in
            if let candidate = candidates.similar(to: stage, in: stages) { similar(candidate, to: stage) }
        }
        let unused = candidates.unused(in: stages)
        if !unused.isEmpty { choices(unused) }
        Button("新しい段階を足す", systemImage: "plus") {
            let stage = NewStage()
            stages.append(stage)
            added = stage.id
        }
        .buttonStyle(.borderless)
        .id(addButton)
        // 足した行の分だけ下がるので、続けて押せるように見せる
        .onChange(of: stages.count) { old, new in
            if new > old { Task { scroller.scrollTo(addButton) } }
        }
    }

    private static let rowHeight: CGFloat = 24

    private func choices(_ unused: [StageCandidates.Candidate]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // 同じ行に出し、重ねるたびに候補の位置が動かないようにする
            Text(pointed.map(explanation) ?? "段階の候補")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            WrappingRow(spacing: 6) {
                ForEach(unused) { candidate in
                    Button(candidate.name, systemImage: "plus") {
                        candidates.add(candidate, to: &stages)
                        // 消えたボタンからは、離れたことが知らされない
                        pointed = nil
                    }
                    .buttonStyle(CandidateButtonStyle(isPointed: pointed == candidate))
                    .onHover { isInside in
                        if isInside { pointed = candidate } else if pointed == candidate { pointed = nil }
                    }
                    .accessibilityLabel("\(candidate.name)を足す")
                    .accessibilityHint(explanation(of: candidate))
                }
            }
        }
    }

    /// 押すと何が起きるか
    private func explanation(of candidate: StageCandidates.Candidate) -> String {
        let index = candidates.place(for: candidate, in: stages).index
        let place = index == 0 ? "先頭" : "「\(stages[index - 1].name)」の次"
        return "\(place)に足す・残額から\(candidate.deducts ? "引く" : "引かない")"
    }

    /// 重ねた候補が入る位置に、線を引くか
    private func insertionEdge(of stage: NewStage) -> VerticalEdge? {
        guard let pointed, let row = stages.firstIndex(where: { $0.id == stage.id }) else { return nil }
        let index = candidates.place(for: pointed, in: stages).index
        return index == row + 1 ? .bottom : index == 0 && row == 0 ? .top : nil
    }

    /// 同じ意味の段階が、少し違う名前で増えないように知らせる。違う段階のこともあるので、止めない
    private func similar(_ candidate: StageCandidates.Candidate, to stage: NewStage) -> some View {
        HStack {
            Text("「\(stage.name)」に似た「\(candidate.name)」があります")
                .foregroundStyle(.secondary)
            Spacer()
            Button("「\(candidate.name)」にする") {
                guard let index = stages.firstIndex(where: { $0.id == stage.id }) else { return }
                stages[index].use(candidate)
            }
            .controlSize(.small)
        }
        .font(.callout)
    }

    private func row(_ stage: Binding<NewStage>) -> some View {
        // 名前を空にしても、どの段階を直しているかが分かるようにする
        let original = stage.wrappedValue.folder?.stage.name
        let name = stage.wrappedValue.name.isEmpty ? original ?? "" : stage.wrappedValue.name
        let isFilled = isFilled(stage.wrappedValue)
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                .help("ドラッグして並べ替える")
                .accessibilityHidden(true)
            StageNameField(name: stage.name, id: stage.wrappedValue.id, original: original, added: $added)
            BranchMenu(name: name, branch: stage.branch, used: Set(stages.compactMap(\.branch)))
            Button("\(name)を消す", systemImage: "minus.circle") { remove(stage.wrappedValue) }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                // 色を決めると、押せないときの薄い表示が無くなる
                .foregroundStyle(isFilled ? .quaternary : .secondary)
                .disabled(isFilled)
                .help(isFilled ? "案件などが入っているので消せません" : "この段階を消す")
                .accessibilityHint(isFilled ? "案件などが入っているので消せません" : "")
            Toggle("\(name)を残額から引く", isOn: stage.deducts).labelsHidden().toggleStyle(.checkbox)
                .help("この段階の案件を、残額から引く")
        }
        .listRowBackground(rowBackground(stage.wrappedValue))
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

    /// 枝の色と、候補の入る位置の線。行の端まで届くように、背景に描く
    private func rowBackground(_ stage: NewStage) -> some View {
        let edge = insertionEdge(of: stage)
        return Rectangle()
            .fill(stage.branch.map { BranchMark.color(of: $0).opacity(0.12) } ?? .clear)
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if edge != nil { Rectangle().fill(.tint).frame(height: 2) }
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

/// 候補のボタン。重ねると、選べることが色で分かる
private struct CandidateButtonStyle: ButtonStyle {
    let isPointed: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.label.labelStyle(.iconOnly).imageScale(.small)
            configuration.label.labelStyle(.titleOnly).lineLimit(1)
        }
        .font(.callout)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .foregroundStyle(isPointed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(
            isPointed ? AnyShapeStyle(.tint) : AnyShapeStyle(Look.well),
            in: .rect(cornerRadius: Look.controlRadius)
        )
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: Look.controlRadius).strokeBorder(.separator)
            }
        }
        .opacity(configuration.isPressed ? 0.7 : 1)
        .contentShape(.rect)
    }
}

/// 左から並べ、入りきらなければ次の行へ送る
struct WrappingRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(of: subviews, in: proposal.width ?? .infinity)
        // 渡された幅をそのまま使う。端数が丸められると、並べるときに折り返す場所が変わる
        return CGSize(
            width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for (subview, frame) in zip(subviews, frames(of: subviews, in: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(of subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        return subviews.map { subview in
            var size = subview.sizeThatFits(.unspecified)
            // 1 つで行より長い名前は、行の幅で省略する
            size.width = min(size.width, width)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowHeight = 0
            }
            defer {
                origin.x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            return CGRect(origin: origin, size: size)
        }
    }
}

/// `StageList` の上に置く、列の見出し
struct StageListHeader: View {
    let title: String

    var body: some View {
        HStack {
            Text(title).font(.headline).foregroundStyle(.primary)
            Spacer()
            Text("枝").help("途中で手続きが分かれるときに選ぶ")
            Text("残額から引く").padding(.leading, 8)
        }
        .font(.caption).foregroundStyle(.secondary)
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
    /// すでにある段階の、今の名前
    let original: String?
    @Binding var added: NewStage.ID?
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(
            original.map { "\($0)の名前" } ?? "段階の名前", text: $name, prompt: Text(original ?? "段階の名前")
        )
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
