import Foundation

protocol FileSystemServing: Sendable {
    func fileExists(atPath path: String) -> Bool
    func materializeItemIfNeeded(at url: URL) throws
    func fileSize(at url: URL) -> Int64
    func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) -> FileManager.DirectoryEnumerator?
    func removeItem(at url: URL) throws
    func replaceItem(at originalURL: URL, with newURL: URL) throws
    func trashItem(at url: URL) throws
}

struct DefaultFileSystemService: FileSystemServing {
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

    func replaceItem(at originalURL: URL, with newURL: URL) throws {
        _ = try FileManager.default.replaceItemAt(originalURL, withItemAt: newURL, backupItemName: nil, options: [])
    }

    func trashItem(at url: URL) throws {
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
    }
}
