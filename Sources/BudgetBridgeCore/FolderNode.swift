import Foundation

/// 読み取ったフォルダの木。ファイルシステムからどう集めたかは知らない。
public struct FolderNode: Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        case file
        case folder([FolderNode])
        /// フォルダだが、まだ中を読めていない (オフラインなど)
        case unreadFolder
    }

    /// 画面に出る名前。Finder と同じく、`/` を含むことがある
    public let name: String
    public let content: Content

    public init(name: String, content: Content) {
        self.name = name
        self.content = content
    }

    public static func folder(_ name: String, _ children: [FolderNode] = []) -> FolderNode {
        FolderNode(name: name, content: .folder(children))
    }

    public static func file(_ name: String) -> FolderNode {
        FolderNode(name: name, content: .file)
    }

    public static func unreadFolder(_ name: String) -> FolderNode {
        FolderNode(name: name, content: .unreadFolder)
    }

    var isFolder: Bool { content != .file }

    var children: [FolderNode] {
        if case .folder(let children) = content { children } else { [] }
    }

    public var folders: [FolderNode] { children.filter(\.isFolder) }
}

/// ルートからの位置。ルート自身は空。
public struct FolderPath: Hashable, Sendable, CustomStringConvertible {
    public let components: [String]

    public init(_ components: [String] = []) {
        self.components = components.map(\.precomposedStringWithCanonicalMapping)
    }

    public var name: String? { components.last }
    public var parent: FolderPath { FolderPath(components.dropLast()) }
    public var description: String { components.joined(separator: " > ") }

    func appending(_ name: String) -> FolderPath { FolderPath(components + [name]) }

    /// 自分自身も含む
    public func isInside(_ ancestor: FolderPath) -> Bool { components.starts(with: ancestor.components) }
}
