import Foundation

// Each window awaits one image at a time, so FIFO admission rotates between jobs.
actor WorkLimiter {
    static let conversions = WorkLimiter(limit: 3)
    static let discovery = WorkLimiter(limit: 2)

    private var available: Int
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []
    var waitingCount: Int { waiters.count }

    init(limit: Int) {
        precondition(limit > 0)
        available = limit
    }

    func run<T: Sendable>(_ work: @Sendable () async -> T) async -> T? {
        guard !Task.isCancelled else { return nil }
        if available > 0 {
            available -= 1
        } else {
            let id = UUID()
            let admitted = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    waiters.append((id, continuation))
                }
            } onCancel: {
                Task { await self.cancel(id) }
            }
            guard admitted else { return nil }
        }
        defer {
            if waiters.isEmpty {
                available += 1
            } else {
                waiters.removeFirst().continuation.resume(returning: true)
            }
        }
        guard !Task.isCancelled else { return nil }
        return await work()
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: false)
    }
}

// Folder claims cover all descendants because outputs are written beside inputs.
@MainActor
final class DropReservations {
    static let shared = DropReservations()
    private var claims: [UUID: Set<String>] = [:]

    func reserve(_ urls: [URL], format: OutputFormat, owner: UUID) -> Bool {
        var paths = Set<String>()
        for url in urls {
            paths.insert(key(url))
            if InputFileClassifier.isSupportedImage(at: url) {
                paths.insert(key(ConversionWritePlan.destinationURL(for: url, format: format)))
            }
        }
        for active in claims.values {
            if paths.contains(where: { overlaps($0, active) }) ||
                active.contains(where: { overlaps($0, paths) }) {
                return false
            }
        }
        claims[owner, default: []].formUnion(paths)
        return true
    }

    func release(_ owner: UUID) {
        claims[owner] = nil
    }

    private func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
    }

    private func overlaps(_ path: String, _ other: Set<String>) -> Bool {
        var current = path
        while !other.contains(current) {
            guard current != "/", !current.isEmpty else { return false }
            current = (current as NSString).deletingLastPathComponent
        }
        return true
    }
}
