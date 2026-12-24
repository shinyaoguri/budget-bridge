import CoreServices
import Foundation

/// フォルダの下のどこかが変わったことを知らせる。何が変わったかは伝えないので、受けた側が読み直す。
///
/// 手元に取得していないフォルダの中の変更は届かない。取りこぼしに備えて、一定間隔の読み直しと併せて使う
/// (docs/decisions/0144)。
public enum FolderWatcher {
    /// 続けて起きた変更をまとめる間隔 (秒)。移動は元と先の 2 つの変更になるので、片方だけの状態を見せない
    private static let latency = 0.5

    /// 待つのをやめるまで、変わるたびに 1 つ届く。受け取る前に重なった分は 1 つにまとめる
    public static func changes(in folder: URL) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let watch = Watch { continuation.yield() }
            continuation.onTermination = { _ in watch.stop() }
            watch.start(folder, latency: latency)
        }
    }

    /// `stream` に触れるのも、知らせが届くのも `queue` の中だけにする
    private final class Watch: @unchecked Sendable {
        private let queue = DispatchQueue(label: "FolderWatcher")
        private let onChange: @Sendable () -> Void
        private var stream: FSEventStreamRef?
        private var isStopped = false

        init(onChange: @escaping @Sendable () -> Void) {
            self.onChange = onChange
        }

        /// 場所を調べるのに待つことがあるので、呼んだスレッドでは行わない
        func start(_ folder: URL, latency: TimeInterval) {
            queue.async { [self] in
                guard !isStopped else { return }
                // 監視が続く間は自分を残す。`stop` で手放す
                let info = Unmanaged.passRetained(self)
                var context = FSEventStreamContext(
                    version: 0, info: info.toOpaque(), retain: nil, release: nil, copyDescription: nil)
                let created = FSEventStreamCreate(
                    nil,
                    { _, info, _, _, _, _ in
                        guard let info else { return }
                        Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue().onChange()
                    },
                    &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                    latency,
                    // ルート自身の移動や削除も知らせる
                    FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot))
                guard let created else { return info.release() }
                FSEventStreamSetDispatchQueue(created, queue)
                stream = created
                if !FSEventStreamStart(created) { discard() }
            }
        }

        func stop() {
            queue.async { [self] in
                isStopped = true
                discard()
            }
        }

        private func discard() {
            guard let stream else { return }
            self.stream = nil
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            Unmanaged.passUnretained(self).release()
        }
    }
}
