import XCTest
@testable import NovaCore

final class TransformShelfTests: XCTestCase {
    func testImageSelectionGetsFormatShrinkBackgroundThenZipTiles() {
        let actions = TransformAction.available(for: [.image], writableImages: [.jpeg, .heic, .png])
        let groups = TransformIntent.groups(for: actions)
        XCTAssertEqual(groups.map(\.intent), [.format, .shrink, .background, .zip])
        XCTAssertEqual(groups[0].actions, [.convert(.jpeg), .convert(.heic), .convert(.png)])
        XCTAssertEqual(groups[1].actions, [.resize(.half), .resize(.max1920), .resize(.max1280)])
    }

    func testMixedSelectionOrdersTilesAndMergeNeedsTwoPDFs() {
        let one = TransformIntent.groups(for: TransformAction.available(for: [.video, .pdf], writableImages: []))
        XCTAssertEqual(one.map(\.intent), [.format, .compress, .trim, .gif, .zip])
        // Video and PDF compression share one tile.
        XCTAssertEqual(one[1].actions, [.compressVideo(.p1080), .compressVideo(.p720), .compressPDF])
        XCTAssertEqual(one[2].actions, [.trimVideo(seconds: 10), .trimVideo(seconds: 30)])
        let two = TransformIntent.groups(for: TransformAction.available(for: [.pdf, .pdf], writableImages: []))
        XCTAssertEqual(two.map(\.intent), [.compress, .merge, .zip])
        XCTAssertEqual(TransformIntent.groups(for: TransformAction.available(for: [.other], writableImages: [.png])).map(\.intent), [.zip])
        XCTAssertTrue(TransformIntent.groups(for: []).isEmpty)
    }

    func testSourceFormatIsNeverOffered() {
        let writable: [TransformImageFormat] = [.jpeg, .heic, .png]
        let png = TransformSource(kind: .image, typeIdentifier: "public.png")
        let jpeg = TransformSource(kind: .image, typeIdentifier: "public.jpeg")
        func formats(_ sources: [TransformSource]) -> [TransformAction] {
            TransformAction.available(for: sources, writableImages: writable).filter { TransformIntent.of($0) == .format }
        }
        XCTAssertEqual(formats([png]), [.convert(.jpeg), .convert(.heic)])
        XCTAssertEqual(formats([jpeg]), [.convert(.heic), .convert(.png)])
        XCTAssertEqual(formats([png, png]), [.convert(.jpeg), .convert(.heic)])
        // Mixed: a format stays while any file would change; each file skips its own format.
        XCTAssertEqual(formats([png, jpeg]), [.convert(.jpeg), .convert(.heic), .convert(.png)])
        XCTAssertFalse(TransformAction.convert(.png).accepts(png))
        XCTAssertTrue(TransformAction.convert(.png).accepts(jpeg))
        // Unknown type: nothing is hidden.
        XCTAssertEqual(formats([TransformSource(kind: .image)]).count, 3)
    }

    func testSourceContainerIsNeverOffered() {
        let mov = TransformSource(kind: .video, typeIdentifier: "com.apple.quicktime-movie")
        let mp4 = TransformSource(kind: .video, typeIdentifier: "public.mpeg-4")
        let m4v = TransformSource(kind: .video, typeIdentifier: "com.apple.m4v-video")
        func containers(_ sources: [TransformSource]) -> [TransformAction] {
            TransformAction.available(for: sources, writableImages: []).filter { TransformIntent.of($0) == .format }
        }
        XCTAssertEqual(containers([mov]), [.convertVideo(.mp4)])
        XCTAssertEqual(containers([mp4]), [.convertVideo(.mov)])
        XCTAssertEqual(containers([m4v]), [.convertVideo(.mov)])
        XCTAssertEqual(containers([mov, mp4]), [.convertVideo(.mp4), .convertVideo(.mov)])
        XCTAssertFalse(TransformAction.convertVideo(.mov).accepts(mov))
        XCTAssertFalse(TransformAction.convertVideo(.mp4).accepts(TransformSource(kind: .image, typeIdentifier: "public.png")))
    }

    func testOnlyLossyFormatsAskQuality() {
        XCTAssertTrue(TransformAction.convert(.jpeg).asksQuality)
        XCTAssertTrue(TransformAction.convert(.heic).asksQuality)
        XCTAssertFalse(TransformAction.convert(.png).asksQuality)
        XCTAssertFalse(TransformAction.resize(.half).asksQuality)
        XCTAssertFalse(TransformAction.convertVideo(.mp4).asksQuality)
    }

    func testRunSummaryProgressAndFinish() {
        let waiting = TransformRunSummary([.running(nil), .running(nil)])
        XCTAssertNil(waiting.fraction)
        XCTAssertFalse(waiting.isFinished)
        let half = TransformRunSummary([.running(0.5), .running(nil)])
        XCTAssertEqual(half.fraction ?? -1, 0.25, accuracy: 0.0001)
        let mixed = TransformRunSummary([.done, .running(0.5), .failed])
        XCTAssertEqual(mixed.fraction ?? -1, 2.5 / 3, accuracy: 0.0001)
        XCTAssertEqual(mixed.finished, 2)
        let over = TransformRunSummary([.done, .failed, .cancelled])
        XCTAssertTrue(over.isFinished)
        XCTAssertEqual([over.done, over.failed, over.cancelled], [1, 1, 1])
        XCTAssertTrue(TransformRunSummary([]).isFinished)
    }

    func testSavedPercentOnlyWhenSmaller() {
        XCTAssertEqual(TransformSizeChange.savedPercent(from: 1_000, to: 380), 62)
        XCTAssertNil(TransformSizeChange.savedPercent(from: 1_000, to: 1_200))
        XCTAssertNil(TransformSizeChange.savedPercent(from: 1_000, to: 998))
        XCTAssertNil(TransformSizeChange.savedPercent(from: 0, to: 10))
    }

    func testPermissionFailuresRelocateButFullDiskDoesNot() {
        XCTAssertTrue(TransformSaveFailure.isPermission([(NSCocoaErrorDomain, NSFileWriteNoPermissionError)]))
        XCTAssertTrue(TransformSaveFailure.isPermission([(NSCocoaErrorDomain, 4), (NSPOSIXErrorDomain, 1)]))
        XCTAssertTrue(TransformSaveFailure.isPermission([(NSPOSIXErrorDomain, 30)]))
        XCTAssertFalse(TransformSaveFailure.isPermission([(NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)]))
        XCTAssertFalse(TransformSaveFailure.isPermission([(NSPOSIXErrorDomain, 28)]))
    }

    func testOutputFoldersSkipUnwritableAndDuplicates() {
        let desktop = URL(fileURLWithPath: "/Users/a/Desktop", isDirectory: true)
        let downloads = URL(fileURLWithPath: "/Users/a/Downloads", isDirectory: true)
        let own = URL(fileURLWithPath: "/Users/a/Library/Nova", isDirectory: true)
        let all = TransformOutputFolder.candidates(source: desktop, fallbacks: [downloads, desktop, own]) { _ in true }
        XCTAssertEqual(all, [desktop, downloads, own])
        let skipped = TransformOutputFolder.candidates(source: desktop, fallbacks: [downloads, own]) { $0 != desktop }
        XCTAssertEqual(skipped, [downloads, own])
        let none = TransformOutputFolder.candidates(source: desktop, fallbacks: [downloads]) { _ in false }
        XCTAssertEqual(none, [desktop, downloads])
    }
}
