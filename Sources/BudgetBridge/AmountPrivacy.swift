import BudgetBridgeCore
import SwiftUI

extension EnvironmentValues {
    /// 金額を見せるか。渡し忘れた画面で見えてしまわないように、初めの値は隠す方にする
    @Entry var amounts = AmountDisplay.hidden
}

/// 金額を隠しているか。アプリ全体で 1 つだけ持つ (docs/decisions/0253)
@MainActor @Observable final class AmountPrivacy {
    private(set) var amounts: AmountDisplay
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        amounts = defaults.bool(forKey: AppSetting.hidesAmountsAtLaunch) ? .hidden : .shown
    }

    func toggle() { amounts = amounts == .shown ? .hidden : .shown }

    /// ほかのアプリに移った。戻っても隠したままにする。間違えて前面に出しただけのときに、見えてしまわないようにする
    func leaveApp() {
        if defaults.bool(forKey: AppSetting.hidesAmountsOnLeaving) { amounts = .hidden }
    }

    var toggleTitle: String { amounts == .shown ? "金額を隠す" : "金額を見せる" }
}

/// ツールバーの目のボタン
struct AmountToggle: View {
    @Environment(AmountPrivacy.self) private var privacy

    var body: some View {
        Button(privacy.toggleTitle, systemImage: privacy.amounts == .shown ? "eye" : "eye.slash") {
            privacy.toggle()
        }
        .help("\(privacy.toggleTitle) (⇧⌘H)")
    }
}

/// 設定のウィンドウの、金額の表示の欄
struct AmountSettings: View {
    @AppStorage(AppSetting.hidesAmountsAtLaunch) private var hidesAtLaunch = false
    @AppStorage(AppSetting.hidesAmountsOnLeaving) private var hidesOnLeaving = false

    var body: some View {
        Section("金額の表示") {
            Toggle("起動したとき、金額を隠しておく", isOn: $hidesAtLaunch)
            Toggle("ほかのアプリに移ったら、金額を隠す", isOn: $hidesOnLeaving)
            Text("隠した金額は、目のボタンか ⇧⌘H で見せるまで「\(AmountDisplay.mask)」と出ます。フォルダの名前は変わらないので、Finder では見えます。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 金額の入ることがある入力欄。隠している間は代わりの文を出し、押すと、欄を離れるまで中身を見せる
struct ConcealedField<Field: View>: View {
    @Environment(\.amounts) private var amounts
    private let label: String?
    private let alignment: HorizontalAlignment
    private let shown: String
    private let isConcealed: Bool
    private let revealed: Binding<Bool>?
    private let field: Field
    @State private var isRevealedHere = false
    @FocusState private var isFocused: Bool

    /// - Parameters:
    ///   - label: 欄の名前。入力欄に名前を出していなければ `nil`
    ///   - shown: 画面に出してよい形
    ///   - value: 欄の中身。`shown` と同じなら、隠すものは無い
    ///   - alignment: 代わりの文を寄せる側。元の欄に合わせる
    ///   - isRevealed: 欄の外の部品と一緒に見せるときに渡す
    init(
        _ label: String? = nil, shown: String, of value: String,
        alignment: HorizontalAlignment? = nil, isRevealed: Binding<Bool>? = nil,
        @ViewBuilder field: () -> Field
    ) {
        self.label = label
        self.alignment = alignment ?? (label == nil ? .leading : .trailing)
        self.shown = shown
        isConcealed = shown != value
        revealed = isRevealed
        self.field = field()
    }

    private var isRevealed: Binding<Bool> { revealed ?? $isRevealedHere }

    var body: some View {
        content
            // 空の欄に打ち始めたときに、途中で隠れないように、欄に入ったら見せておく
            .onChange(of: isFocused) { isRevealed.wrappedValue = isFocused }
            // 打っている間に隠したら、その欄も隠す
            .onChange(of: amounts) {
                guard amounts == .hidden else { return }
                isRevealed.wrappedValue = false
                isFocused = false
            }
    }

    @ViewBuilder private var content: some View {
        if !isConcealed || isRevealed.wrappedValue {
            field.focused($isFocused)
                .task(id: isRevealed.wrappedValue) { if isRevealed.wrappedValue { isFocused = true } }
        } else if let label {
            LabeledContent(label) { button }
        } else {
            button
        }
    }

    private var button: some View {
        Button {
            isRevealed.wrappedValue = true
        } label: {
            Text(shown).multilineTextAlignment(alignment == .leading ? .leading : .trailing)
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("押すと、入力している間だけ見えます")
        .accessibilityHint("押すと、入力している間だけ見えます")
    }
}

/// 隠している金額の候補を見せるボタン
struct RevealButton: View {
    @Binding var isRevealed: Bool

    var body: some View {
        Button("金額を見て選ぶ", systemImage: "eye") { isRevealed = true }
    }
}
