import BudgetBridgeCore
import CoreGraphics
import Foundation
import PDFKit
import Vision

/// PDF か写真から取り出した文字
public struct DocumentText: Sendable {
    public enum Source: Sendable {
        /// PDF に入っている文字
        case embedded
        /// 画像の PDF の文字を認識したもの
        case recognized
        /// 写真の文字を認識したもの
        case photo
    }

    public let lines: [String]
    public let source: Source

    public init(lines: [String], source: Source) {
        self.lines = lines
        self.source = source
    }
}

public enum DocumentReadError: Error {
    /// 開けないか、パスワードが要る
    case unreadable
    /// 品物や値札など、書類ではなさそうな写真
    case notDocument
}

/// 書類の中身を読む。すべてこの Mac の中で行い、外部へは送らない
public enum DocumentReader {
    /// 金額や日付は最初の数ページにあるので、長い書類の全体は読まない
    private static let maxPages = 5

    /// ファイルの取得は長く止まることがあるので、ここでは行わない。読んだ中身を受け取る
    public static func text(of data: Data) async throws -> DocumentText {
        guard let document = PDFDocument(data: data) else { return try await photoText(of: data) }
        guard !document.isLocked else { throw DocumentReadError.unreadable }
        let pages = (0..<min(document.pageCount, maxPages)).compactMap { document.page(at: $0) }
        let embedded = pages.compactMap(\.string).joined(separator: "\n")
        if isMeaningful(embedded) {
            return DocumentText(lines: pages.flatMap { rows(of: words(in: $0)) }, source: .embedded)
        }
        var lines: [String] = []
        for image in pages.compactMap(image(of:)) { lines += try await recognize(image) }
        return DocumentText(lines: lines, source: .recognized)
    }

    private static func photoText(of data: Data) async throws -> DocumentText {
        let photos = Photo.images(in: data, max: maxPages)
        guard !photos.isEmpty else { throw DocumentReadError.unreadable }
        var lines: [String] = []
        for photo in photos { lines += try await Photo.lines(in: photo) }
        // 値札の額などが、もっともらしく入力欄に入るのを防ぐ。件名の案も頼ませない
        guard DocumentFacts(lines: lines).isLikelyDocument else { throw DocumentReadError.notDocument }
        return DocumentText(lines: lines, source: .photo)
    }

    /// 透かしだけの PDF や、文字に直せない PDF を、文字の入ったものと取り違えない
    static func isMeaningful(_ text: String) -> Bool {
        text.count { $0.isLetter || $0.isNumber } >= 20 && text.contains { ("0"..."9").contains($0) }
    }

    private static func image(of page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .cropBox)
        // 小さい文字も読める細かさにしつつ、大判の図面で広がりすぎないようにする
        let scale = min(200.0 / 72.0, 4_000 / max(bounds.width, bounds.height, 1))
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        return page.thumbnail(of: size, for: .cropBox).cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func recognize(_ image: CGImage) async throws -> [String] {
        let pieces = try await observations(in: image).compactMap { found in
            found.topCandidates(1).first.map { (text: $0.string, box: found.boundingBox.cgRect) }
        }
        return rows(of: pieces)
    }

    static func observations(in image: CGImage) async throws -> [RecognizedTextObservation] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [.init(identifier: "ja-JP"), .init(identifier: "en-US")]
        return try await request.perform(on: image)
    }

    /// PDF に入っている文字を、空白で区切った言葉ごとに、見える向きでの位置と一緒に取り出す
    ///
    /// `PDFPage.string` は書かれた順に近く、見出しをまとめて先に書いた PDF では、値と別の行になる。
    private static func words(in page: PDFPage) -> [(text: String, box: CGRect)] {
        guard let text = page.string else { return [] }
        let upright = page.transform(for: .cropBox)
        return text.split(whereSeparator: \.isWhitespace).compactMap { word in
            page.selection(for: NSRange(word.startIndex..<word.endIndex, in: text)).map {
                (text: String(word), box: $0.bounds(for: page).applying(upright))
            }
        }
    }

    /// 横に並んだ文字を、左から順につないで 1 行にする
    ///
    /// 小さい字から先に行を作る。大きい字は上下の行にも重なるので、先に置くと、隣の行の文字を引き寄せる。
    ///
    /// - Parameter pieces: 位置は、左下を原点とする
    static func rows(of pieces: [(text: String, box: CGRect)]) -> [String] {
        var rows: [[(text: String, box: CGRect)]] = []
        for piece in pieces.sorted(by: { $0.box.height < $1.box.height }) {
            let distances = rows.map { row in
                row.filter { isAligned($0.box, piece.box) }.map { abs($0.box.midY - piece.box.midY) }.min()
            }
            if let nearest = distances.compactMap(\.self).min(), let row = distances.firstIndex(of: nearest) {
                rows[row].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.sorted { $0[0].box.midY > $1[0].box.midY }.map { row in
            row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
        }
    }

    /// 低い方の半分より多くが、縦に重なっているか
    private static func isAligned(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        min(lhs.maxY, rhs.maxY) - max(lhs.minY, rhs.minY) > min(lhs.height, rhs.height) / 2
    }
}
