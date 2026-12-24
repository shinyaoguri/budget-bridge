import Foundation

/// システムのエラーの領域と番号。
///
/// エラーの文にはフォルダや書類の名前が入ることがあるので、報告に使えるよう、番号だけを取り出す。
public struct ErrorCodes: Hashable, Sendable {
    /// 外側から順に、元になったエラーをたどったもの
    private let steps: [Step]

    private struct Step: Hashable {
        let domain: String
        let code: Int
    }

    /// 名前をそのまま出してよい領域。ほかの領域は、何が入っているか分からないので名前を出さない
    private static let knownDomains = [NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain]
    /// たどる深さ。報告を短く保つ
    private static let depth = 3

    public init(_ error: any Error) {
        var steps: [Step] = []
        var current: NSError? = error as NSError
        while let error = current, steps.count < Self.depth {
            let domain = Self.knownDomains.contains(error.domain) ? error.domain : "ほかの領域"
            steps.append(Step(domain: domain, code: error.code))
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self.steps = steps
    }

    /// `errno` の番号
    public init(posix code: Int32) { steps = [Step(domain: NSPOSIXErrorDomain, code: Int(code))] }

    public var text: String { steps.map { "\($0.domain) \($0.code)" }.joined(separator: " ← ") }
}
