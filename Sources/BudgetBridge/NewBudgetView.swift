import BudgetBridgeCore
import Foundation
import SwiftUI

/// 新しい予算の内容を打つシート。閉じるまで、フォルダは変えない
struct NewBudgetView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var new: NewBudget
    /// 作った予算の位置を受け取る
    let created: (FolderPath) -> Void
    @State private var isCreating = false
    /// 作ろうとして、できなかった理由
    @State private var failure: String?
    /// まとまりの一覧と、それを下に開く欄の位置
    @State private var periods = PeriodList()
    @State private var periodFrame = CGRect.zero

    nonisolated private static let sheet = "newBudget"

    private var choices: [PeriodList.Choice] {
        (store.ledger ?? Ledger()).periodChoices(typed: new.period)
    }

    private var plan: Result<NewBudget.Plan, NewBudgetProblem> {
        Result { () throws(NewBudgetProblem) in try store.plan(for: new, in: store.ledger ?? Ledger()) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroller in form(scroller) }
                .disabled(isCreating)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("できあがるフォルダ").font(.headline)
                result
                if new.amount.isEmpty {
                    Text("金額が無いので、残額は計算しません").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            HStack {
                if isCreating { ProgressView().controlSize(.small) }
                Spacer()
                Button("キャンセル", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("作る", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isCreating || (try? plan.get()) == nil)
            }
            .padding(16)
        }
        .frame(width: 480, height: 720)
        .overlay(alignment: .topLeading) { if periods.isOpen, !choices.isEmpty, !isCreating { periodList } }
        .coordinateSpace(.named(Self.sheet))
        .onChange(of: [new.name, new.amount, new.period]) { failure = nil }
        .onChange(of: new.stages) { failure = nil }
    }

    private func form(_ scroller: ScrollViewProxy) -> some View {
        Form {
            Section("新しい予算") {
                TextField("予算の名前", text: $new.name, prompt: Text("例: 科研費A")).onSubmit(create)
                TextField("金額", text: $new.amount, prompt: Text("例: 120万円")).onSubmit(create)
                PeriodField(period: $new.period, list: $periods, choices: choices, submit: create)
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .named(Self.sheet))
                    } action: {
                        periodFrame = $0
                    }
            }
            Section {
                StageList(stages: $new.stages, scroller: scroller) {
                    new.deducts($0, in: store.ledger ?? Ledger())
                }
            } header: {
                HStack {
                    Text("段階").font(.headline).foregroundStyle(.primary)
                    Spacer()
                    Text("枝").help("途中で手続きが分かれるときに選ぶ")
                    Text("残額から引く").padding(.leading, 8)
                }
                .font(.caption).foregroundStyle(.secondary)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if new.stages.contains(where: { $0.branch != nil }) {
                        Text("枝の違う段階は、どれか 1 つの枝だけを通ります。次の「―」の段階で合流します")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    missingRules
                }
            }
        }
        .formStyle(.grouped)
    }

    /// まねた予算の設定が分からず、チェックの初期値を決められないこと
    @ViewBuilder private var missingRules: some View {
        if let model = new.model, new.isMissingRules(in: store.ledger ?? Ledger()) {
            Label(
                "「\(model.description)」の設定を読めていないので、残額から引かない段階を引き継げません。チェックを確かめてください",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption).foregroundStyle(.orange)
        }
    }

    /// フォームの中に置くと行の枠で切れるので、シート全体に重ねる。外を押せば閉じる
    private var periodList: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(.rect).onTapGesture { periods.close() }
            PeriodListView(
                choices: choices, current: new.period, highlighted: periods.highlighted,
                maxWidth: periodFrame.width
            ) {
                new.period = $0.name
                periods.close()
            }
            // 打った文字と同じく、欄の右端に揃える
            .frame(width: periodFrame.width, alignment: .trailing)
            .offset(x: periodFrame.minX, y: periodFrame.maxY + 6)
        }
    }

    @ViewBuilder private var result: some View {
        switch plan {
        case .success(let plan):
            let file = plan.rules.text.isEmpty ? "" : "と「\(BalanceRules.fileName)」"
            Text("\(plan.budget.description) の中に、段階 \(plan.stages.count) 個\(file)").textSelection(.enabled)
        case .failure(let problem) where problem.isUnfilled:
            // まだ入れていないだけなので、間違いのようには見せない
            Text(problem.message).foregroundStyle(.secondary)
        case .failure(let problem):
            Label(problem.message, systemImage: "pencil.slash").foregroundStyle(.red)
        }
        if let failure { Label(failure, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
    }

    private func create() {
        guard !isCreating, (try? plan.get()) != nil else { return }
        isCreating = true
        failure = nil
        Task {
            if let budget = await store.create(new) {
                created(budget)
                dismiss()
            } else {
                // 帯はシートの後ろに隠れるので、ここに出す
                failure = store.problem
                store.problem = nil
                isCreating = false
            }
        }
    }
}

/// 段階を上から順に並べるリスト。番号は見せず、並べた順にアプリが付ける
private struct StageList: View {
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

extension CalendarDate {
    /// この Mac の時刻での今日
    static var today: CalendarDate {
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: .now)
        // 2000〜2099 年の外では作れない。年度の初期値に使うだけなので、近い年で補う
        return CalendarDate(year: now.year ?? 2026, month: now.month ?? 4, day: now.day ?? 1)
            ?? CalendarDate(year: 2099, month: 4, day: 1)!
    }
}
