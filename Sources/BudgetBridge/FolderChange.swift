import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation

/// フォルダ 1 つの、ディスク上の場所と、ルートから見た位置
struct Place: Hashable, Sendable {
    let url: URL
    let path: FolderPath

    /// 中の、画面に出る名前がこれになるフォルダ
    func child(_ name: String) -> Place {
        Place(url: FolderWriter.child(of: url, named: name), path: FolderPath(path.components + [name]))
    }

    /// 同じ場所で、画面に出る名前だけを変えたもの
    func renamed(to name: String) -> Place {
        Place(url: FolderWriter.renamed(url, to: name), path: FolderPath(path.parent.components + [name]))
    }
}

/// フォルダの変更 1 つ。操作ごとに、行うのと取り消すのに要る値だけを持つ。
///
/// 操作を足すときは、ここと `Operation` に `case` を加える。書き忘れたところはコンパイルが通らない。
enum FolderChange: Sendable {
    /// 取引を、ほかの段階か予算へ動かす
    case move(Relocation)
    /// 取引の名前を変える
    case rename(Relocation)
    case create(CaseCreation)
    /// 作った取引を、作ったときのままならゴミ箱へ移す
    case uncreate(CaseCreation)
    /// 予算のフォルダを、段階ごと作る
    case createBudget(BudgetCreation)
    /// 作った予算のフォルダを、作ったときのままならゴミ箱へ移す
    case discardBudget(BudgetCreation)
    /// 管理の対象から外す。名前の先頭の印だけを変える
    case exclude(Relocation)
    /// 管理の対象に戻す
    case include(Relocation)
    /// すでにある取引に書類を足す
    case addDocument(DocumentAddition)
    /// 足した書類を、足したときのままなら元の場所へ戻す
    case discardDocument(DocumentAddition)
    /// 取引の中身をすべて別の取引へ移し、元の取引をゴミ箱へ移す
    case merge(CaseUnion)
    /// まとめた取引を、まとめたときのままなら、元の 2 つに分ける
    case separate(CaseUnion, MergedCase)
    /// 予算の名前・金額・段階と、メモを変える
    case editBudget(BudgetRevision)
    /// 支出の種別の一覧と色を、ルートと予算のメモに書く。順に行い、途中でできなくなったら、済んだものを戻す
    case editKinds([FolderStep])
    /// これから作る予算の段階を、ルートのメモに書く
    case editStartingStages([FolderStep])
    /// まとまりの名前を変える
    case renamePeriod(Relocation)
    /// 予算のフォルダを、中身ごとゴミ箱へ移す。取り消せない
    case deleteBudget(Place)
    /// 取引のフォルダを、中身ごとゴミ箱へ移す。取り消せない
    case deleteCase(Place)

    /// フォルダ 1 つの移動か改名
    struct Relocation: Sendable {
        let source: Place
        let destination: Place

        var reversed: Relocation { Relocation(source: destination, destination: source) }
    }

    struct CaseCreation: Sendable {
        let folder: Place
        /// `メモ.txt` の中身。`nil` なら入れない
        let memo: Data?
        /// 入れる書類。入れた後は、実際に付けた名前と、元を片付けたかを持つ
        var documents: [SourceDocument]
    }

    struct BudgetCreation: Sendable {
        /// 予算のフォルダ。まとまりも一緒に作るなら、まとまりのフォルダ
        let folder: Place
        let contents: [NewFolder]
        let memo: Data?
        /// 案内を置くルート
        let root: URL
        /// ルートに無ければ置く案内。置いた後は、実際に置いたものだけにする
        var guides: [RootGuide]
    }

    struct DocumentAddition: Sendable {
        let item: Place
        /// 足した後は、実際に付けた名前と、元を片付けたかを持つ
        var document: SourceDocument
    }

    struct CaseUnion: Sendable {
        /// 中身を移す取引。まとめると無くなる
        let source: Place
        let target: Place
        /// 分けるときに使う記録。まとめるまでは `nil`
        var merged: MergedCase?
    }

    struct BudgetRevision: Sendable {
        /// 変える前の予算の位置
        let budget: FolderPath
        /// 変えた後の予算の位置
        let result: FolderPath
        /// 順に行うこと。途中でできなくなったら、済んだものを戻す
        let steps: [FolderStep]
        /// `steps` で名前が変わるフォルダ
        let renames: [FolderRename]

        var reversed: BudgetRevision {
            BudgetRevision(
                budget: result, result: budget, steps: steps.reversed().map(\.reversed),
                renames: renames.reversedRenames)
        }
    }
}

extension FolderChange {
    /// 操作の種類だけ。画面の文と報告は、値を見ずにこれだけで決める
    enum Operation: CaseIterable {
        case move, rename, create, uncreate, createBudget, discardBudget, exclude, include
        case addDocument, editBudget, editKinds, editStartingStages, renamePeriod, deleteBudget, deleteCase
        case discardDocument, merge, separate

        /// 「取り消す」と「やり直す」のメニューに出す名前
        var undoName: String {
            switch self {
            case .move: "取引の移動"
            case .rename: "取引の名前の変更"
            case .create, .uncreate: "取引の作成"
            case .createBudget, .discardBudget: "予算の作成"
            case .exclude, .include: "対象外の変更"
            case .addDocument, .discardDocument: "書類の追加"
            case .merge, .separate: "取引のまとめ"
            case .editBudget: "予算の変更"
            case .editKinds: "支出の種別の変更"
            case .editStartingStages: "新しい予算の段階の変更"
            case .renamePeriod: "まとまりの名前の変更"
            case .deleteBudget: "予算の削除"
            case .deleteCase: "取引の削除"
            }
        }
    }

    var operation: Operation {
        switch self {
        case .move: .move
        case .rename: .rename
        case .create: .create
        case .uncreate: .uncreate
        case .createBudget: .createBudget
        case .discardBudget: .discardBudget
        case .exclude: .exclude
        case .include: .include
        case .addDocument: .addDocument
        case .discardDocument: .discardDocument
        case .merge: .merge
        case .separate: .separate
        case .editBudget: .editBudget
        case .editKinds: .editKinds
        case .editStartingStages: .editStartingStages
        case .renamePeriod: .renamePeriod
        case .deleteBudget: .deleteBudget
        case .deleteCase: .deleteCase
        }
    }

    /// 取り消すための、逆向きの変更。取り消せなければ `nil`
    var reversed: FolderChange? {
        switch self {
        case .move(let relocation): .move(relocation.reversed)
        case .rename(let relocation): .rename(relocation.reversed)
        case .create(let creation): .uncreate(creation)
        case .uncreate(let creation): .create(creation)
        case .createBudget(let creation): .discardBudget(creation)
        case .discardBudget(let creation): .createBudget(creation)
        case .exclude(let relocation): .include(relocation.reversed)
        case .include(let relocation): .exclude(relocation.reversed)
        case .addDocument(let addition): .discardDocument(addition)
        case .discardDocument(let addition): .addDocument(addition)
        case .merge(let union): union.merged.map { .separate(union, $0) }
        case .separate(let union, _): .merge(union)
        case .editBudget(let revision): .editBudget(revision.reversed)
        case .editKinds(let steps): .editKinds(steps.reversed().map(\.reversed))
        case .editStartingStages(let steps): .editStartingStages(steps.reversed().map(\.reversed))
        case .renamePeriod(let relocation): .renamePeriod(relocation.reversed)
        case .deleteBudget, .deleteCase: nil
        }
    }

    /// 場所の変わるフォルダ
    var renames: [FolderRename] {
        switch self {
        case .move(let relocation), .rename(let relocation), .exclude(let relocation),
            .include(let relocation), .renamePeriod(let relocation):
            [FolderRename(from: relocation.source.path, to: relocation.destination.path)]
        case .editBudget(let revision): revision.renames
        case .create, .uncreate, .createBudget, .discardBudget, .addDocument, .discardDocument, .merge,
            .separate, .editKinds, .editStartingStages, .deleteBudget, .deleteCase:
            []
        }
    }

    /// 取引に入れた書類
    var addedDocuments: [SourceDocument] {
        switch self {
        case .create(let creation): creation.documents
        case .addDocument(let addition): [addition.document]
        case .move, .rename, .uncreate, .createBudget, .discardBudget, .exclude, .include, .discardDocument,
            .merge, .separate, .editBudget, .editKinds, .editStartingStages, .renamePeriod, .deleteBudget,
            .deleteCase:
            []
        }
    }

    /// できなかったときに、理由に添えて名前を出すもの。書類についての理由には、書類の名前が入っているので `nil`
    var subject: FolderPath? {
        switch self {
        case .move(let relocation), .rename(let relocation), .exclude(let relocation),
            .include(let relocation), .renamePeriod(let relocation):
            relocation.source.path
        case .create(let creation), .uncreate(let creation): creation.folder.path
        case .createBudget(let creation), .discardBudget(let creation): creation.folder.path
        case .merge(let union), .separate(let union, _): union.source.path
        case .editBudget(let revision): revision.budget
        case .deleteBudget(let folder), .deleteCase(let folder): folder.path
        // ルートの名前を添えても、何のことか伝わらない
        case .addDocument, .discardDocument, .editKinds, .editStartingStages: nil
        }
    }

    /// 実際のフォルダを変える。終わるまで戻らないので、画面のスレッドから呼ばない
    ///
    /// - Returns: 実際に行った変更。取り消すときは、これを逆向きにする
    func perform(
        move: (_ source: URL, _ destination: URL) throws -> Void, trash: (URL) throws -> Void
    ) throws -> FolderChange {
        switch self {
        case .move(let relocation), .rename(let relocation), .exclude(let relocation),
            .include(let relocation), .renamePeriod(let relocation):
            try move(relocation.source.url, relocation.destination.url)
        case .editBudget(let revision):
            try FolderWriter.perform(revision.steps, move: move, trash: trash)
        case .editKinds(let steps), .editStartingStages(let steps):
            try FolderWriter.perform(steps, move: move, trash: trash)
        case .create(var creation):
            creation.documents = try FolderWriter.create(
                creation.folder.url, memo: creation.memo, documents: creation.documents, trash: trash)
            return .create(creation)
        case .uncreate(let creation):
            try FolderWriter.discard(
                creation.folder.url, memo: creation.memo, documents: creation.documents, trash: trash)
        case .createBudget(var creation):
            try FolderWriter.create(
                creation.folder.url, containing: creation.contents, memo: creation.memo)
            // 案内が無くても使えるので、置けなくても予算の作成は止めない
            creation.guides = creation.guides.filter {
                (try? FolderWriter.addGuide($0, to: creation.root)) == true
            }
            return .createBudget(creation)
        case .discardBudget(let creation):
            try FolderWriter.discard(
                creation.folder.url, containing: creation.contents, memo: creation.memo, trash: trash)
            for guide in creation.guides {
                try? FolderWriter.discardGuide(guide, from: creation.root, trash: trash)
            }
        case .deleteBudget(let folder), .deleteCase(let folder):
            try FolderWriter.discardWithContents(folder.url, trash: trash)
        case .addDocument(var addition):
            addition.document = try FolderWriter.add(addition.document, to: addition.item.url, trash: trash)
            return .addDocument(addition)
        case .discardDocument(let addition):
            try FolderWriter.discard(addition.document, from: addition.item.url, trash: trash)
        case .merge(var union):
            union.merged = try FolderWriter.merge(
                union.source.url, into: union.target.url, move: move, trash: trash)
            return .merge(union)
        case .separate(let union, let merged):
            try FolderWriter.separate(merged, from: union.target.url, move: move, trash: trash)
        }
        return self
    }
}
