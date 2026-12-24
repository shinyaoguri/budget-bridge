import BudgetBridgeCore
import SwiftUI

/// カンバンに出す案件をラベルで絞るメニュー。ツールバーに置く
struct LabelFilterMenu: View {
    @Binding var filter: LabelFilter
    let budget: Budget

    var body: some View {
        let choices = filter.choices(in: [budget])
        Menu {
            ForEach(choices, id: \.label) { choice in
                Toggle(
                    "#\(choice.label) (\(choice.count) 件)",
                    isOn: Binding(
                        get: { filter.labels.contains(choice.label) },
                        set: { _ in filter.toggle(choice.label) }))
            }
        } label: {
            Label(
                "ラベルで絞り込む",
                systemImage: filter.isEmpty
                    ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        // 無いと、メニューの印の名前 (chevron.pulldown) が読み上げられる
        .accessibilityLabel("ラベルで絞り込む")
        .disabled(choices.isEmpty)
        .help(choices.isEmpty ? "この予算には、ラベルの付いた案件がありません" : "ラベルで絞り込む")
    }
}

/// 絞っている条件。一部しか出ていないことを、絞っている間はいつも示す
struct LabelFilterBar: View {
    @Binding var filter: LabelFilter
    /// 今見ている範囲の予算
    let budgets: [Budget]

    var body: some View {
        if !filter.isEmpty {
            HStack(spacing: 8) {
                ForEach(filter.labels, id: \.self) { label in
                    Button {
                        filter.toggle(label)
                    } label: {
                        HStack(spacing: 4) {
                            Text("#\(label)").lineLimit(1)
                            Image(systemName: "xmark").font(.caption)
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .help("「#\(label)」を条件から外す")
                    .accessibilityLabel("「#\(label)」を条件から外す")
                }
                Text(filter.summary(of: budgets)).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize()
                Button("解除") { filter = LabelFilter() }.buttonStyle(.link).fixedSize()
                    .help("すべての案件を出す")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .barPadding()
        }
    }
}

extension LabelFilter {
    /// 件数と小計が一部の分だと分かるようにする
    func summary(of budgets: [Budget]) -> String {
        let cases = budgets.flatMap(\.cases)
        return "\(cases.count) 件中 \(cases.count { matches($0.name) }) 件を表示"
    }
}
