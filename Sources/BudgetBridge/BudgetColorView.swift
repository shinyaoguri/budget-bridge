import BudgetBridgeCore
import SwiftUI

extension Color {
    init(_ color: BudgetColor) {
        self.init(
            .sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255,
            blue: Double(color.blue) / 255)
    }
}

extension EnvironmentValues {
    /// 予算に付けた色。`ContentView` が入れる
    @Entry var budgetColors: [FolderPath: BudgetColor] = [:]
}

extension View {
    /// 中のグラフを、この予算の色で塗る。色を付けていなければ、アクセント色のままにする
    func budgetTint(_ budget: FolderPath) -> some View { modifier(BudgetTint(budget: budget)) }
}

private struct BudgetTint: ViewModifier {
    @Environment(\.budgetColors) private var colors
    let budget: FolderPath

    func body(content: Content) -> some View { content.tint(colors[budget].map { Color($0) }) }
}

/// いろいろな予算の取引が混ざる一覧で、予算の名前の前に置く印。色を付けていなければ、何も出さない
struct BudgetDot: View {
    @Environment(\.budgetColors) private var colors
    let budget: FolderPath

    var body: some View {
        if let color = colors[budget] {
            // 予算の名前が、隣に文字で出ている
            Circle().fill(Color(color)).frame(width: 8, height: 8).accessibilityHidden(true)
        }
    }
}

extension ColorInput.Problem: InputProblem {
    var isUnfilled: Bool { self == .unfilled }
}

/// 予算の色を選ぶシート。用意した色を押すか、RGB の値で決める。決定を押すと、予算のメモに書く
struct BudgetColorView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.amounts) private var amounts
    @State var edit: BudgetColorEdit
    @State private var submission = SheetSubmission()

    private var color: Result<BudgetColor?, ColorInput.Problem> {
        Result { () throws(ColorInput.Problem) in try edit.input.color() }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("「\(amounts.hiding(in: edit.budgetName))」の色").font(.headline).lineLimit(2)
                    Spacer()
                    Button("色を付けない") { edit.input.choose(nil) }
                }
                ColorInputFields(input: $edit.input)
            }
            .padding(20)
            .disabled(submission.isRunning)
            SheetFooter(
                title: "見え方", submission: submission, confirmLabel: "決定",
                canConfirm: (try? color.get()) != nil, confirm: confirm
            ) {
                InputOutcome(outcome: color, ready: sample).frame(minHeight: 32)
            } notes: {
                Text("予算の「\(Memo.fileName)」に書くので、フォルダを共有している Mac でも同じ色になります").foregroundStyle(.secondary)
            } extraButtons: {
            }
        }
        .frame(width: 460)
        .onChange(of: edit) { submission.forgetRefusal() }
    }

    /// 左の一覧での見え方。使っていない予算でも色が分かるよう、割合は見本の値にする
    private func sample(_ color: BudgetColor?) -> some View {
        HStack(spacing: 10) {
            UsageRing(balance: nil, sampleRatio: 0.6)
            Text(edit.budgetName).lineLimit(1)
            Spacer()
            Text(color?.code ?? "色なし").foregroundStyle(.secondary).textSelection(.enabled)
        }
        .tint(color.map { Color($0) })
    }

    private func confirm() {
        guard (try? color.get()) != nil else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                try await store.save(edit)
                return []
            }
            if isDone { dismiss() }
        }
    }
}

/// 色を 1 つ決める欄。用意した色と、RGB の値
struct ColorInputFields: View {
    @Binding var input: ColorInput

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 10)

    var body: some View {
        let chosen = try? input.color()
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: Self.columns, spacing: 10) {
                ForEach(BudgetColor.presets, id: \.self) { preset in
                    Swatch(preset: preset, isChosen: preset.color == chosen) { input.choose(preset.color) }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(ColorInput.Channel.allCases, id: \.self, content: channel)
            }
        }
    }

    private func channel(_ channel: ColorInput.Channel) -> some View {
        GridRow {
            Text(channel.name)
            Slider(value: level(of: channel), in: 0...255)
                .tint(Self.tint(of: channel)).accessibilityLabel(channel.name)
            TextField(channel.name, text: $input[channel], prompt: Text("0〜255"))
                .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit()
                .multilineTextAlignment(.trailing).frame(width: 64)
        }
    }

    private static func tint(of channel: ColorInput.Channel) -> Color {
        switch channel {
        case .red: .red
        case .green: .green
        case .blue: .blue
        }
    }

    private func level(of channel: ColorInput.Channel) -> Binding<Double> {
        Binding(
            get: { Double(input.level(of: channel)) },
            set: { input.setLevel(UInt8($0.rounded()), of: channel) })
    }
}

/// 用意した色の 1 つ
private struct Swatch: View {
    let preset: BudgetColor.Preset
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Circle().fill(Color(preset.color))
                .frame(width: 26, height: 26)
                .overlay {
                    if isChosen {
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                    }
                }
                .padding(3)
                .overlay { if isChosen { Circle().strokeBorder(.primary, lineWidth: 1.5) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(preset.name)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
