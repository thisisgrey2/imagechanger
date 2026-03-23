import Darwin
import Foundation

protocol FinderMetadataServing: Sendable {
    func metadata(for url: URL) throws -> FileMetadata
    func applyMetadata(_ metadata: FileMetadata, to url: URL) throws
}

struct FileMetadata: Sendable {
    var tagNames: [String]
    var labelNumber: Int?
    var creationDate: Date?
    var contentModificationDate: Date?
    var userTagsData: Data?
    var finderInfoData: Data?
    var finderCommentData: Data?

    var isEmpty: Bool {
        tagNames.isEmpty &&
            labelNumber == nil &&
            creationDate == nil &&
            contentModificationDate == nil &&
            userTagsData == nil &&
            finderInfoData == nil &&
            finderCommentData == nil
    }
}

struct DefaultFinderMetadataService: FinderMetadataServing {
    private static let userTagsXattrName = "com.apple.metadata:_kMDItemUserTags"
    private static let finderInfoXattrName = "com.apple.FinderInfo"
    private static let finderCommentXattrName = "com.apple.metadata:kMDItemFinderComment"

    func metadata(for url: URL) throws -> FileMetadata {
        let resourceValues = try url.resourceValues(forKeys: [
            .tagNamesKey,
            .labelNumberKey,
            .creationDateKey,
            .contentModificationDateKey,
        ])

        return FileMetadata(
            tagNames: resourceValues.tagNames ?? [],
            labelNumber: resourceValues.labelNumber,
            creationDate: resourceValues.creationDate,
            contentModificationDate: resourceValues.contentModificationDate,
            userTagsData: try extendedAttribute(named: Self.userTagsXattrName, for: url),
            finderInfoData: try extendedAttribute(named: Self.finderInfoXattrName, for: url),
            finderCommentData: try extendedAttribute(named: Self.finderCommentXattrName, for: url)
        )
    }

    func applyMetadata(_ metadata: FileMetadata, to url: URL) throws {
        var values = URLResourceValues()
        values.labelNumber = metadata.labelNumber
        var mutableURL = url

        if #available(macOS 26.0, *) {
            values.tagNames = metadata.tagNames
        }

        try mutableURL.setResourceValues(values)

        try setExtendedAttribute(named: Self.userTagsXattrName, data: metadata.userTagsData, for: url)
        try setExtendedAttribute(named: Self.finderInfoXattrName, data: metadata.finderInfoData, for: url)
        try setExtendedAttribute(named: Self.finderCommentXattrName, data: metadata.finderCommentData, for: url)

        var dateValues = URLResourceValues()
        dateValues.creationDate = metadata.creationDate
        dateValues.contentModificationDate = metadata.contentModificationDate
        try mutableURL.setResourceValues(dateValues)
    }

    private func extendedAttribute(named name: String, for url: URL) throws -> Data? {
        let path = url.path
        let size = getxattr(path, name, nil, 0, 0, 0)

        if size == -1 {
            if errno == ENOATTR {
                return nil
            }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }

        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { rawBuffer in
            getxattr(path, name, rawBuffer.baseAddress, size, 0, 0)
        }

        if result == -1 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }

        return data
    }

    private func setExtendedAttribute(named name: String, data: Data?, for url: URL) throws {
        let path = url.path

        guard let data else {
            let result = removexattr(path, name, 0)
            if result == -1 && errno != ENOATTR {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            return
        }

        let result = data.withUnsafeBytes { rawBuffer in
            setxattr(path, name, rawBuffer.baseAddress, data.count, 0, 0)
        }

        if result == -1 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }
}
