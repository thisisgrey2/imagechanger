import Foundation
import Testing
@testable import ImageRenamerApp

struct InputSupportTests {
    @Test
    func directoryURLsAreClassifiedAsDirectories() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(InputFileClassifier.disposition(for: directory) == .directory)
    }

    @Test
    func extensionAliasesResolveToExpectedFormats() {
        #expect(InputFileClassifier.imageFormat(for: testURL("photo.jpg")) == .jpeg)
        #expect(InputFileClassifier.imageFormat(for: testURL("photo.jpeg")) == .jpeg)
        #expect(InputFileClassifier.imageFormat(for: testURL("archive.jp2")) == .jpeg2000)
        #expect(InputFileClassifier.imageFormat(for: testURL("archive.j2k")) == .jpeg2000)
        #expect(InputFileClassifier.imageFormat(for: testURL("photo.heif")) == .heic)
        #expect(InputFileClassifier.imageFormat(for: testURL("photo.heic")) == .heic)
        #expect(InputFileClassifier.imageFormat(for: testURL("scan.tif")) == .tiff)
        #expect(InputFileClassifier.imageFormat(for: testURL("scan.tiff")) == .tiff)
    }

    @Test
    func videoFilesAreIgnoredBeforeQueueing() {
        #expect(InputFileClassifier.disposition(for: testURL("clip.mp4")) == .ignoredVideo)
        #expect(InputFileClassifier.acceptedDropURLs(from: [
            testURL("photo.jpg"),
            testURL("clip.mp4"),
            testURL("movie.mov"),
        ]) == [testURL("photo.jpg")])
    }

    @Test
    func knownImageFormatsRespectRuntimeDecoderCapabilities() {
        let jpegAndPngOnly = ImageDecodingCapabilities(supportedTypeIdentifiers: ["public.jpeg", "public.png"])
        let jpeg2000Only = ImageDecodingCapabilities(supportedTypeIdentifiers: ["public.jpeg-2000"])

        #expect(InputFileClassifier.disposition(for: testURL("photo.jpg"), capabilities: jpegAndPngOnly) == .supportedImage)
        #expect(InputFileClassifier.disposition(for: testURL("graphic.avif"), capabilities: jpegAndPngOnly) == .unsupportedImage)
        #expect(InputFileClassifier.disposition(for: testURL("layout.psd"), capabilities: jpegAndPngOnly) == .unsupportedImage)
        #expect(InputFileClassifier.disposition(for: testURL("notes.txt"), capabilities: jpegAndPngOnly) == .unsupported)
        #expect(InputFileClassifier.disposition(for: testURL("archive.jp2"), capabilities: jpeg2000Only) == .supportedImage)
        #expect(InputFileClassifier.disposition(for: testURL("archive.jp2"), capabilities: jpegAndPngOnly) == .unsupportedImage)
    }
}
