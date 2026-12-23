import Foundation
import Observation
import Sparkle

/// アプリの新しい版の状態。Sparkle から離して、画面とテストが使う
@MainActor @Observable
final class AppUpdate {
    /// ダウンロードと検証が済み、入れ替えるだけになった版
    struct Ready {
        let version: String
        /// 変更内容のページ
        let page: URL?
        /// 終了の確認を経て、入れ替えて再起動する。終了を取り消しても、もう一度呼べる
        let install: () -> Void
    }

    private(set) var ready: Ready?
    /// 人が更新を確かめられるか。確かめている途中と、更新を使わないアプリでは `false`
    var canCheck = false

    /// 準備ができたことを受け取る。押さないまま終了しても、そのときに更新される
    func prepare(_ update: Ready) { ready = update }

    func install() { ready?.install() }

    /// 更新を使うか。手元で組み立てたものがリリースした版に置き換わらないよう、版の付いたアプリだけにする
    static func isEnabled(version: String?) -> Bool {
        guard let version else { return false }
        let numbers = version.split(separator: ".", omittingEmptySubsequences: false).map { UInt($0) }
        return numbers.count == 3 && !numbers.contains(nil) && numbers.contains { $0 != 0 }
    }
}

/// Sparkle とのやり取り。1 日 1 回確かめ、裏でダウンロードする設定は `Info.plist` にある
@MainActor
final class Updater: NSObject, SPUUpdaterDelegate {
    let update = AppUpdate()
    private var controller: SPUStandardUpdaterController?
    private var observation: NSKeyValueObservation?

    /// 更新の確認を始める。更新を使わないアプリでは何もしない
    func start(version: String? = Bundle.main.infoDictionary?["CFBundleVersion"] as? String) {
        guard controller == nil, AppUpdate.isEnabled(version: version) else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) {
            [weak self] _, change in
            let canCheck = change.newValue ?? false
            // Sparkle は画面のスレッドで知らせる
            MainActor.assumeIsolated { self?.update.canCheck = canCheck }
        }
        self.controller = controller
        controller.startUpdater()
    }

    /// 人が頼んだ確認。結果は Sparkle の画面で出す
    func check() { controller?.checkForUpdates(nil) }

    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        update.prepare(
            AppUpdate.Ready(
                version: item.displayVersionString, page: item.infoURL, install: immediateInstallHandler))
        // 更新を始める時機を、こちらで決める
        return true
    }
}
