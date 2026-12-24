import AppKit
import BudgetBridgeCore
import SwiftUI

/// まとまりを打つ欄。押すと、すでにあるまとまりの一覧が開く。
///
/// 標準の `textInputSuggestions` は使わない。一覧から Return で選ぶと `onSubmit` まで動いて予算ができ、
/// 開いたまま打ち直した名前が、前に選んだ行で置き換わることがある。
struct PeriodField: View {
    @Binding var period: String
    @Binding var list: PeriodList
    let choices: [PeriodList.Choice]
    let submit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent("まとまり") {
            HStack(spacing: 6) {
                TextField("まとまり", text: typed, prompt: Text("例: 2026年度"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isFocused)
                    .onSubmit(submit)
                    .onKeyPress(.downArrow) { handle { list.move(by: 1, in: choices) } }
                    .onKeyPress(.upArrow) { handle { list.move(by: -1, in: choices) } }
                    .onKeyPress(.escape) { list.isOpen ? handle { list.close() } : .ignored }
                    .onKeyPress(.return) { list.highlighted == nil ? .ignored : handle(choose) }
                Button("まとまりの一覧", systemImage: "chevron.down") {
                    isFocused = true
                    list.open()
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        }
        // 同じ文字を貼り直すなどして結果が変わらないと、上の `typed` は呼ばれない。選びかけが残ると、
        // 次の Return で欄に見えているものと違うまとまりになる
        .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification)) { _ in
            if isFocused, list.highlighted != nil { list.typed() }
        }
        .onChange(of: isFocused) { isFocused ? list.open() : list.close() }
    }

    /// 打ったときだけ一覧を開き直す。一覧から選んだときは `period` が直接変わる
    private var typed: Binding<String> {
        Binding {
            period
        } set: {
            guard $0 != period else { return }
            period = $0
            list.typed()
        }
    }

    private func choose() {
        if let choice = list.confirm() { period = choice.name }
    }

    /// 日本語の変換中のキーは、変換の候補を選ぶためのもの
    private func handle(_ action: () -> Void) -> KeyPress.Result {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() {
            return .ignored
        }
        action()
        return .handled
    }
}

/// 欄の下に重ねる一覧
struct PeriodListView: View {
    let choices: [PeriodList.Choice]
    let current: String
    let highlighted: PeriodList.Choice?
    let maxWidth: CGFloat
    let choose: (PeriodList.Choice) -> Void
    @State private var hovered: PeriodList.Choice?

    private static let rowHeight: CGFloat = 26

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(choices, id: \.self) { choice in
                        Button {
                            choose(choice)
                        } label: {
                            row(choice)
                        }
                        .buttonStyle(.plain)
                        .onHover { hovered = $0 ? choice : nil }
                    }
                }
            }
            .onChange(of: highlighted) { if let highlighted { proxy.scrollTo(highlighted) } }
        }
        .frame(height: Self.rowHeight * CGFloat(min(choices.count, 6)))
        // いちばん長い名前に合わせる。長すぎる名前は、欄の幅で省略する
        .frame(minWidth: 100, maxWidth: maxWidth)
        .fixedSize(horizontal: true, vertical: false)
        .padding(5)
        .background(.background, in: .rect(cornerRadius: Look.cardRadius))
        .overlay { RoundedRectangle(cornerRadius: Look.cardRadius).strokeBorder(.separator) }
        // まとめてから影を付けないと、文字にも影が付く
        .compositingGroup()
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }

    private func row(_ choice: PeriodList.Choice) -> some View {
        let isActive = (hovered ?? highlighted) == choice
        return HStack(spacing: 4) {
            switch choice {
            case .existing(let name):
                Image(systemName: "checkmark").frame(width: 14).opacity(name == current ? 1 : 0)
                Text(name)
            case .new(let name):
                Image(systemName: "plus").frame(width: 14)
                Text("「\(name)」を新しく作る")
            }
        }
        .lineLimit(1)
        .padding(.leading, 4).padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.rowHeight)
        .foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(
            isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear),
            in: .rect(cornerRadius: Look.controlRadius)
        )
        .contentShape(.rect)
    }
}
