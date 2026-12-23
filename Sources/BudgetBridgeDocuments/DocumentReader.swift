import CoreGraphics
import Foundation
import PDFKit
import Vision

/// PDF から取り出した文字
public struct DocumentText: Sendable {
    public enum Source: Sendable {
        /// PDF に入っている文字
        case embedded
        /// 画像の文字を認識したもの
        case recognized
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
}

/// 書類の中身を読む。すべてこの Mac の中で行い、外部へは送らない
public enum DocumentReader {
    /// 金額や日付は最初の数ページにあるので、長い書類の全体は読まない
    private static let maxPages = 5

    /// ファイルの取得は長く止まることがあるので、ここでは行わない。読んだ中身を受け取る
    public static func text(of data: Data) async throws -> DocumentText {
        guard let document = PDFDocument(data: data), !document.isLocked else {
            throw DocumentReadError.unreadable
        }
        let pages = (0..<min(document.pageCount, maxPages)).compactMap { document.page(at: $0) }
        let embedded = pages.compactMap(\.string).joined(separator: "\n")
        if isMeaningful(embedded) {
            return DocumentText(
                lines: embedded.split(whereSeparator: \.isNewline).map(String.init), source: .embedded)
        }
        var lines: [String] = []
        for image in pages.compactMap(image(of:)) { lines += try await recognize(image) }
        return DocumentText(lines: lines, source: .recognized)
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
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [.init(identifier: "ja-JP"), .init(identifier: "en-US")]
        let pieces = try await request.perform(on: image).compactMap { found in
            found.topCandidates(1).first.map { (text: $0.string, box: found.boundingBox.cgRect) }
        }
        return rows(of: pieces)
    }

    /// 横に並んだ文字を、左から順につないで 1 行にする
    ///
    /// - Parameter pieces: 位置は、左下を原点とする
    static func rows(of pieces: [(text: String, box: CGRect)]) -> [String] {
        var rows: [[(text: String, box: CGRect)]] = []
        for piece in pieces.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first,
                abs(first.box.midY - piece.box.midY) < min(first.box.height, piece.box.height) / 2
            {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
        }
    }
}
