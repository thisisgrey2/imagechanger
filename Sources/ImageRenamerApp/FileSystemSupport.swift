import AppKit
import Foundation

protocol FileSystemServing: Sendable {
    func fileExists(atPath path: String) -> Bool
    func materializeItemIfNeeded(at url: URL) throws
    func fileSize(at url: URL) -> Int64
    func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) -> FileManager.DirectoryEnumerator?
    func removeItem(at url: URL) throws
    func replaceItem(at originalURL: URL, with newURL: URL) throws
    func ensureVisible(at url: URL) throws
    func trashItem(at url: URL) throws
}

struct DefaultFileSystemService: FileSystemServing {
    private let primaryTrash: @Sendable (URL) throws -> Void

    init(primaryTrash: @escaping @Sendable (URL) throws -> Void = { url in
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
    }) {
        self.primaryTrash = primaryTrash
    }

    func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    func materializeItemIfNeeded(at url: URL) throws {
        let keys: Set<URLResourceKey> = [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey,
        ]
        let initialValues = try url.resourceValues(forKeys: keys)

        guard initialValues.isUbiquitousItem == true else {
            return
        }

        if initialValues.ubiquitousItemDownloadingStatus == URLUbiquitousItemDownloadingStatus.current {
            return
        }

        try FileManager.default.startDownloadingUbiquitousItem(at: url)

        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            let refreshedValues = try url.resourceValues(forKeys: keys)
            if refreshedValues.ubiquitousItemDownloadingStatus == URLUbiquitousItemDownloadingStatus.current {
                return
            }

            Thread.sleep(forTimeInterval: 0.2)
        }

        throw CocoaError(.fileReadTooLarge)
    }

    func fileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey])

        if let fileSize = values?.fileSize {
            return Int64(fileSize)
        }

        if let totalAllocated = values?.totalFileAllocatedSize {
            return Int64(totalAllocated)
        }

        if let allocated = values?.fileAllocatedSize {
            return Int64(allocated)
        }

        if let fileAttributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = fileAttributes[.size] as? NSNumber {
            return fileSize.int64Value
        }

        return 0
    }

    func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) -> FileManager.DirectoryEnumerator? {
        FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
    }

    func removeItem(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    func ensureVisible(at url: URL) throws {
        // Read fresh properties after replacement, not the previous file's cached values.
        var output = URL(fileURLWithPath: url.path)
        if try output.resourceValues(forKeys: [.isHiddenKey]).isHidden == false { return }

        var values = URLResourceValues()
        values.isHidden = false
        try output.setResourceValues(values)
        output.removeAllCachedResourceValues()
        guard try output.resourceValues(forKeys: [.isHiddenKey]).isHidden == false else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Could not make \(url.lastPathComponent) visible in Finder."
            ])
        }
    }

    func replaceItem(at originalURL: URL, with newURL: URL) throws {
        _ = try FileManager.default.replaceItemAt(originalURL, withItemAt: newURL, backupItemName: nil, options: [])
    }

    func trashItem(at url: URL) throws {
        do {
            try trashUsingFileManager(at: url)
        } catch {
            let failure = error as NSError
            if failure.domain == NSCocoaErrorDomain,
               failure.code == CocoaError.fileWriteNoPermission.rawValue {
                // Release file coordination before Workspace obtains its own.
                try recycleUsingWorkspace(at: url)
                return
            }
            throw TrashOperationError(underlying: failure)
        }
    }

    private func trashUsingFileManager(at url: URL) throws {
        // iCloud/File Provider owns these items. Coordinate the removal so the
        // provider can prepare it and supply the current URL before trashing.
        if FileManager.default.isUbiquitousItem(at: url) {
            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            var operationError: Error?
            coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { coordinatedURL in
                do {
                    try primaryTrash(coordinatedURL)
                } catch {
                    operationError = error
                }
            }
            if let coordinationError { throw coordinationError }
            if let operationError { throw operationError }
            return
        }
        try primaryTrash(url)
    }

    private func recycleUsingWorkspace(at url: URL) throws {
        let result = WorkspaceRecycleResult()
        DispatchQueue.main.async {
            NSWorkspace.shared.recycle([url]) { _, error in
                result.complete(error: error)
            }
        }
        if let error = result.wait() {
            throw TrashOperationError(underlying: error as NSError)
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw TrashOperationError(underlying: CocoaError(.fileWriteUnknown) as NSError)
        }
    }
}

private final class WorkspaceRecycleResult: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var error: Error?

    func complete(error: Error?) {
        lock.lock()
        self.error = error
        lock.unlock()
        semaphore.signal()
    }

    func wait() -> Error? {
        while semaphore.wait(timeout: .now() + 0.01) != .success {
            if Thread.isMainThread {
                _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
        }
        lock.lock()
        defer { lock.unlock() }
        return error
    }
}

struct TrashOperationError: LocalizedError {
    let underlying: NSError

    var errorDescription: String? {
        var errors = ["\(underlying.domain) \(underlying.code)"]
        if let cause = underlying.userInfo[NSUnderlyingErrorKey] as? NSError {
            errors.append("\(cause.domain) \(cause.code)")
        }
        return "Could not move the original to Trash: \(underlying.localizedDescription) [\(errors.joined(separator: "; "))]. The original was retained."
    }
}
