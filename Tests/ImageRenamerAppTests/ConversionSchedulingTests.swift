import Foundation
import Testing
@testable import ImageRenamerApp

@MainActor
struct ConversionSchedulingTests {
    @Test
    func sixJobsShareThreeSlotsAndCancelledWaiterLosesItsTurn() async throws {
        let limiter = WorkLimiter(limit: 3)
        var jobs: [Task<Int?, Never>] = []
        let probe = AdmissionProbe()
        defer { jobs.forEach { $0.cancel() } }

        for id in 0..<6 {
            jobs.append(Task {
                await limiter.run { await probe.enter(id) }
            })
            try await eventually {
                let waiting = await limiter.waitingCount
                return probe.admitted.count + waiting == id + 1
            }
        }
        #expect(probe.admitted == [0, 1, 2])
        jobs[4].cancel()
        #expect(await jobs[4].value == nil)
        for id in [0, 1, 2, 3, 5] {
            jobs[id].cancel()
            _ = await jobs[id].value
            if id < 2 {
                try await eventually { probe.admitted.count == 4 + id }
            }
        }
        #expect(probe.admitted == [0, 1, 2, 3, 5])
        #expect(await limiter.run { 42 } == 42)
    }

    @Test
    func conflictsIncludeSubfoldersAndMatchingOutputs() {
        let reservations = DropReservations()
        let a = UUID(), b = UUID()
        let folder = testURL("photos")
        let child = folder.appendingPathComponent("nested/a.png")
        #expect(reservations.reserve([folder], format: .heic, owner: a))
        #expect(!reservations.reserve([child], format: .jpg, owner: b))
        #expect(reservations.reserve([testURL("photos-2")], format: .jpg, owner: b))
        reservations.release(a)
        #expect(reservations.reserve([child], format: .heic, owner: b))
        #expect(!reservations.reserve([folder], format: .heic, owner: a))
        #expect(!reservations.reserve([folder.appendingPathComponent("nested/A.jpg")], format: .heic, owner: a))
        #expect(!reservations.reserve([folder.appendingPathComponent("nested/a.heic")], format: .png, owner: a))
    }

    private func eventually(_ check: () async -> Bool) async throws {
        for _ in 0..<500 {
            if await check() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw CancellationError()
    }
}

@MainActor
private final class AdmissionProbe {
    var admitted: [Int] = []

    func enter(_ id: Int) async -> Int {
        admitted.append(id)
        try? await Task.sleep(for: .seconds(10))
        return id
    }
}
