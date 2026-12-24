import BudgetBridgeCore
import SwiftUI

/// カンバンに出す案件をラベルで絞る行。絞っている間は、一部しか出ていないことをいつも示す
struct LabelFilterBar: View {
    @Binding var filter: LabelFilter
    /// 今見ている範囲の予算
    let budgets: [Budget]

    var body: some View {
        let choices = filter.choices(in: budgets)
        if !choices.isEmpty {
            HStack(spacing: 8) {
                Menu("ラベルで絞り込む", systemImage: "line.3.horizontal.decrease") {
                    ForEach(choices, id: \.label) { choice in
                        Toggle(
                            "#\(choice.label) (\(choice.count) 件)",
                            isOn: Binding(
                                get: { filter.labels.contains(choice.label) },
                                set: { _ in filter.toggle(choice.label) }))
                    }
                }
                .fixedSize()
                if !filter.isEmpty {
                    ForEach(filter.labels, id: \.self) { label in
                        Button {
                            filter.toggle(label)
                        } label: {
                            HStack(spacing: 4) {
                                Text("#\(label)").lineLimit(1)
                                Image(systemName: "xmark").font(.caption)
                            }
                        }
                        .help("「#\(label)」を条件から外す")
                        .accessibilityLabel("「#\(label)」を条件から外す")
                    }
                    Text(filter.summary(of: budgets)).foregroundStyle(.secondary).monospacedDigit()
                        .fixedSize()
                    Button("解除") { filter = LabelFilter() }.buttonStyle(.link).fixedSize()
                        .help("すべての案件を出す")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.bottom, 8)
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
