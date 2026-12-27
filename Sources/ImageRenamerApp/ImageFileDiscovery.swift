import Foundation

struct ImageFileDiscovery: Sendable {
    private static let defaultChunkSize = 32

    private let fileSystem: FileSystemServing

    init(fileSystem: FileSystemServing) {
        self.fileSystem = fileSystem
    }

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        var discovered: [URL] = []
        var seen = Set<String>()

        for url in urls {
            switch InputFileClassifier.disposition(for: url) {
            case .directory:
                appendDirectoryContents(at: url, discovered: &discovered, seen: &seen)
            case .supportedImage:
                appendIfUniqueSupportedImage(url, discovered: &discovered, seen: &seen)
            case .ignoredVideo, .unsupportedImage, .unsupported:
                continue
            }
        }

        return discovered.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func discoverDroppedItems(
        _ urls: [URL],
        chunkSize: Int = defaultChunkSize,
        onChunk: @escaping @Sendable ([URL]) async -> Void
    ) async {
        let collector = DiscoveryCollector(
            chunkSize: max(1, chunkSize),
            onChunk: onChunk
        )

        discoverSynchronously(urls, collector: collector)
        await collector.finish()
    }

    private func discoverSynchronously(_ urls: [URL], collector: DiscoveryCollector) {
        for url in urls {
            guard !Task.isCancelled else { return }
            switch InputFileClassifier.disposition(for: url) {
            case .directory:
                appendDirectoryContents(at: url, collector: collector)
            case .supportedImage:
                collector.appendIfUniqueSupportedImage(url)
            case .ignoredVideo, .unsupportedImage, .unsupported:
                continue
            }
        }
    }

    private func appendDirectoryContents(
        at directoryURL: URL,
        discovered: inout [URL],
        seen: inout Set<String>
    ) {
        guard let enumerator = fileSystem.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey]
        ) else {
            return
        }

        for case let nestedURL as URL in enumerator {
            appendIfUniqueSupportedImage(nestedURL, discovered: &discovered, seen: &seen)
        }
    }

    private func appendIfUniqueSupportedImage(
        _ url: URL,
        discovered: inout [URL],
        seen: inout Set<String>
    ) {
        guard InputFileClassifier.isSupportedImage(at: url) else {
            return
        }

        if seen.insert(url.standardizedFileURL.path).inserted {
            discovered.append(url)
        }
    }

    private func appendDirectoryContents(
        at directoryURL: URL,
        collector: DiscoveryCollector
    ) {
        guard let enumerator = fileSystem.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey]
        ) else {
            return
        }

        for case let nestedURL as URL in enumerator {
            guard !Task.isCancelled else { return }
            collector.appendIfUniqueSupportedImage(nestedURL)
        }
    }
}

private final class DiscoveryCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let chunkSize: Int
    private let onChunk: @Sendable ([URL]) async -> Void
    private var seen = Set<String>()
    private var buffer: [URL] = []
    private var emissionTasks: [Task<Void, Never>] = []

    init(
        chunkSize: Int,
        onChunk: @escaping @Sendable ([URL]) async -> Void
    ) {
        self.chunkSize = chunkSize
        self.onChunk = onChunk
    }

    func appendIfUniqueSupportedImage(_ url: URL) {
        guard InputFileClassifier.isSupportedImage(at: url) else {
            return
        }

        let chunk: [URL]? = lock.withLock {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else {
                return nil
            }

            buffer.append(url)

            guard buffer.count >= chunkSize else {
                return nil
            }

            let flushed = buffer.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            buffer.removeAll(keepingCapacity: true)
            return flushed
        }

        guard let chunk else {
            return
        }

        let task = Task {
            await onChunk(chunk)
        }

        lock.withLock {
            emissionTasks.append(task)
        }
    }

    func finish() async {
        let finalChunk: [URL] = lock.withLock {
            guard !buffer.isEmpty else {
                return []
            }

            let flushed = buffer.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            buffer.removeAll(keepingCapacity: false)
            return flushed
        }

        guard !finalChunk.isEmpty else {
            let tasks = lock.withLock {
                let pending = emissionTasks
                emissionTasks.removeAll()
                return pending
            }

            for task in tasks {
                await task.value
            }
            return
        }

        await onChunk(finalChunk)

        let tasks = lock.withLock {
            let pending = emissionTasks
            emissionTasks.removeAll()
            return pending
        }

        for task in tasks {
            await task.value
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
