import AppKit
import BudgetBridgeCore
import BudgetBridgeDocuments
import BudgetBridgeFiles
import SwiftUI

/// 印刷するために、中の PDF を集めている取引
struct PDFGathering: Identifiable {
    let id = UUID()
    let name: String
    /// 待たせている。すぐ終わるときに出すと、帯の分だけカードがずれて戻る
    var isSlow = false
}

/// 取引から集めた PDF と、入れられなかったもの
struct GatheredPDFs {
    let title: String
    let bundle: PrintBundle
    /// 入れられなかった PDF ごとの、名前の入った理由
    let omitted: [String]
}

extension LedgerStore {
    /// 取引の中の PDF をすべて集める。手元に無いものは取得を待つ。フォルダと書類には触れない
    ///
    /// - Returns: 印刷できるものが無いか、途中でやめたら `nil`。理由は帯に出す
    func gatherPDFs(of item: FolderPath) async -> GatheredPDFs? {
        guard gathering == nil else { return nil }
        clearNotices()
        let title = item.name ?? ""
        guard let folder = urls[item] else {
            problem = "「\(title)」が見つからないので、印刷できません。ほかで動かされたか、名前が変わったのかもしれません"
            return nil
        }
        let new = PDFGathering(name: title)
        gathering = new
        defer { if gathering?.id == new.id { gathering = nil } }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if gathering?.id == new.id { gathering?.isSlow = true }
        }

        let listed = await onOwnThread { try FolderScanner.pdfs(in: folder) }
        guard gathering?.id == new.id else { return nil }
        let files: [CaseFile]
        switch listed {
        case .success(let found): files = found
        case .failure(let error):
            problem = "「\(title)」の中の書類を読めないので、印刷できません: \(error.localizedDescription)"
            return nil
        }
        guard !files.isEmpty else {
            problem = "「\(title)」の中に PDF がありません"
            return nil
        }

        // 取得を待って 1 つが止まっても、ほかは先に取得する。順番は変えない
        let read = readPDF
        let tasks = files.map { file in Task { await onOwnThread { try read(file.url) } } }
        let bundle = PrintBundle()
        var omitted: [String] = []
        for (file, task) in zip(files, tasks) {
            let result = await task.value
            guard gathering?.id == new.id else { return nil }
            do { try bundle.add(result.get()) } catch let error as PrintBundle.Problem {
                omitted.append(error.message(for: file.name))
            } catch {
                let reason = error as? DocumentProblem ?? .other(error.localizedDescription)
                omitted.append(reason.message(for: file.name))
            }
        }
        guard !bundle.pages.isEmpty else {
            problem = (["「\(title)」の中に、印刷できる PDF がありません"] + omitted).joined(separator: "\n")
            return nil
        }
        return GatheredPDFs(title: title, bundle: bundle, omitted: omitted)
    }

    /// 集めるのをやめる。取得は途中で止められないので、結果だけを捨てる
    func stopGathering() { gathering = nil }
}

extension PrintBundle.Problem {
    func message(for name: String) -> String {
        switch self {
        case .unreadable: "「\(name)」は、壊れているか PDF ではないので、開けません"
        case .locked: "「\(name)」には、パスワードが付いています"
        case .notPermitted: "「\(name)」は、印刷が許可されていません"
        }
    }
}

/// ウィンドウに重ねて出す、印刷の確認と macOS の印刷画面
@MainActor enum PrintPanel {
    /// 印刷に入らない PDF があることを、紙を使う前に伝える
    ///
    /// - Returns: 残りを印刷するか
    static func confirm(_ pdfs: GatheredPDFs, amounts: AmountDisplay) async -> Bool {
        guard let window = NSApp.mainWindow else { return false }
        let alert = NSAlert()
        alert.messageText = "印刷に入らない PDF が \(pdfs.omitted.count) 件あります"
        alert.informativeText = amounts.hiding(in: pdfs.omitted.joined(separator: "\n"))
        alert.addButton(withTitle: "残りを印刷…")
        alert.addButton(withTitle: "キャンセル")
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    /// 印刷画面を出し、閉じるまで待つ
    ///
    /// - Returns: 画面を出せたか
    static func show(_ pdfs: GatheredPDFs) async -> Bool {
        guard let window = NSApp.mainWindow else { return false }
        let operation = pdfs.bundle.operation(title: pdfs.title)
        let end = PrintEnd()
        await withCheckedContinuation { continuation in
            end.continuation = continuation
            operation.runModal(
                for: window, delegate: end,
                didRun: #selector(PrintEnd.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
        return true
    }

    /// `NSPrintOperation` は、終わったことをセレクターでしか知らせない
    private final class PrintEnd: NSObject {
        var continuation: CheckedContinuation<Void, Never>?

        @objc func printOperationDidRun(
            _ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?
        ) {
            continuation?.resume()
            continuation = nil
        }
    }
}

/// 中の PDF をまとめて印刷するボタン。カードの右クリックと詳細に出す
struct PrintCaseButton: View {
    @Environment(SheetPresenter.self) private var sheets
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let item: FolderPath

    var body: some View {
        Button("PDF をまとめて印刷…", systemImage: "printer") {
            Task { await sheets.printPDFs(of: item) { await PrintPanel.confirm($0, amounts: amounts) } }
        }
        .disabled(store.gathering != nil)
        .help("この取引の中の PDF を、すべて 1 回で印刷する")
    }
}
