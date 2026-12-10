import CoreGraphics
import XCTest
import UniformTypeIdentifiers
@testable import NovaCore

final class TransformPlanTests: XCTestCase {
    func testOutputNameAddsSuffixAndCountsCollisions() {
        let folder = URL(fileURLWithPath: "/tmp/shelf", isDirectory: true)
        let taken: Set<String> = ["/tmp/shelf/Photo-nova.jpg", "/tmp/shelf/Photo-nova 2.jpg"]
        let url = TransformOutputName.url(in: folder, base: "Photo", fileExtension: "jpg") { taken.contains($0.path) }
        XCTAssertEqual(url.lastPathComponent, "Photo-nova 3.jpg")
        let free = TransformOutputName.url(in: folder, base: "Photo", fileExtension: "heic") { taken.contains($0.path) }
        XCTAssertEqual(free.lastPathComponent, "Photo-nova.heic")
        XCTAssertEqual(TransformOutputName.candidate(base: "Notes", fileExtension: "", index: 1), "Notes-nova")
    }

    func testBaseNameKeepsFolderDotsButDropsFileExtension() {
        XCTAssertEqual(TransformOutputName.base(of: URL(fileURLWithPath: "/a/Report.final.pdf"), isDirectory: false), "Report.final")
        XCTAssertEqual(TransformOutputName.base(of: URL(fileURLWithPath: "/a/Photos.v2"), isDirectory: true), "Photos.v2")
    }

    func testResizeNeverUpscalesAndKeepsAspect() {
        XCTAssertNil(TransformResize.max1920.maxPixel(width: 1200, height: 800))
        XCTAssertEqual(TransformResize.max1920.maxPixel(width: 4032, height: 3024), 1920)
        let size = TransformResize.max1280.size(width: 4032, height: 3024)
        XCTAssertEqual(size.width, 1280)
        XCTAssertEqual(size.height, 960)
        XCTAssertEqual(TransformResize.half.maxPixel(width: 1000, height: 3000), 1500)
        XCTAssertNil(TransformResize.half.maxPixel(width: 1, height: 1))
    }

    func testWritableFormatsFollowImageIOList() {
        let formats = TransformImageFormat.writable(identifiers: ["public.jpeg", "public.png", "public.heic"])
        XCTAssertEqual(formats, [.jpeg, .heic, .png])
        XCTAssertTrue(TransformImageFormat.writable(identifiers: ["org.webmproject.webp"]).contains(.webp))
        XCTAssertEqual(TransformImageFormat.resizeOutput(sourceIdentifier: "public.heic", hasAlpha: false, writable: formats), .heic)
        XCTAssertEqual(TransformImageFormat.resizeOutput(sourceIdentifier: "com.compuserve.gif", hasAlpha: true, writable: formats), .png)
        XCTAssertEqual(TransformImageFormat.resizeOutput(sourceIdentifier: "org.webmproject.webp", hasAlpha: false, writable: formats), .jpeg)
    }

    func testKindsFromTypes() {
        XCTAssertEqual(TransformFileKind.of(type: .png, isDirectory: false), .image)
        XCTAssertEqual(TransformFileKind.of(type: .heic, isDirectory: false), .image)
        XCTAssertEqual(TransformFileKind.of(type: .mpeg4Movie, isDirectory: false), .video)
        XCTAssertEqual(TransformFileKind.of(type: .pdf, isDirectory: false), .pdf)
        XCTAssertEqual(TransformFileKind.of(type: .folder, isDirectory: true), .folder)
        XCTAssertEqual(TransformFileKind.of(type: .applicationBundle, isDirectory: true), .other)
        XCTAssertEqual(TransformFileKind.of(type: .plainText, isDirectory: false), .other)
    }

    func testAvailableActionsMatchSelection() {
        let images = TransformAction.available(for: [.image], writableImages: [.jpeg, .png])
        XCTAssertEqual(images.first, .convert(.jpeg))
        XCTAssertTrue(images.contains(.removeBackground))
        XCTAssertFalse(images.contains(.gif))
        XCTAssertEqual(images.last, .zip)
        // Merge needs two PDFs; compress needs one.
        XCTAssertFalse(TransformAction.available(for: [.pdf], writableImages: []).contains(.mergePDF))
        XCTAssertTrue(TransformAction.available(for: [.pdf, .pdf], writableImages: []).contains(.mergePDF))
        XCTAssertEqual(TransformAction.available(for: [.other], writableImages: [.jpeg]), [.zip])
        XCTAssertEqual(TransformAction.available(for: [TransformFileKind](), writableImages: [.jpeg]), [])
        XCTAssertTrue(TransformAction.available(for: [.video], writableImages: []).contains(.trimVideo(seconds: 10)))
        XCTAssertTrue(TransformAction.removeBackground.accepts(.image))
        XCTAssertFalse(TransformAction.removeBackground.accepts(.pdf))
        XCTAssertTrue(TransformAction.zip.isCombining)
    }

    func testArchivesAreNamedByFileNameNotType() {
        let zipType = UTType.zip
        XCTAssertEqual(TransformFileKind.of(type: zipType, isDirectory: false, fileName: "Docs.zip"), .archive)
        XCTAssertEqual(TransformFileKind.of(type: nil, isDirectory: false, fileName: "Backup.TAR.GZ"), .archive)
        XCTAssertEqual(TransformFileKind.of(type: nil, isDirectory: false, fileName: "Photos.part1.rar"), .archive)
        XCTAssertEqual(TransformFileKind.of(type: nil, isDirectory: false, fileName: "Set.7z"), .archive)
        // Office documents are zips underneath; a later RAR volume opens from the first; a folder named ".zip" is a folder.
        XCTAssertEqual(TransformFileKind.of(type: zipType, isDirectory: false, fileName: "Report.docx"), .other)
        XCTAssertEqual(TransformFileKind.of(type: nil, isDirectory: false, fileName: "Photos.part2.rar"), .other)
        XCTAssertEqual(TransformFileKind.of(type: .folder, isDirectory: true, fileName: "Old.zip"), .folder)
        XCTAssertEqual(TransformFileKind.of(type: nil, isDirectory: false, fileName: "notes.gz"), .other)
    }

    func testExtractIsOfferedForArchivesOnly() {
        XCTAssertEqual(TransformAction.available(for: [.archive], writableImages: [.jpeg]), [.extract, .zip])
        XCTAssertFalse(TransformAction.available(for: [.other], writableImages: []).contains(.extract))
        XCTAssertFalse(TransformAction.extract.isCombining)
        XCTAssertTrue(TransformAction.extract.accepts(.archive))
        XCTAssertFalse(TransformAction.extract.accepts(.pdf))
        XCTAssertEqual(TransformIntent.groups(for: [.extract, .zip]).map(\.intent), [.extract, .zip])
    }

    func testArchiveBaseNamesDropEveryArchivePart() {
        XCTAssertEqual(TransformArchivePlan.base(of: "Data.tar.gz"), "Data")
        XCTAssertEqual(TransformArchivePlan.base(of: "Docs.zip"), "Docs")
        XCTAssertEqual(TransformArchivePlan.base(of: "Photos.part01.rar"), "Photos")
        XCTAssertEqual(TransformArchivePlan.base(of: "v1.2.7z"), "v1.2")
        XCTAssertEqual(TransformArchivePlan.base(of: ".zip"), ".zip")
    }

    func testSingleTopLevelFolderIsUnwrapped() {
        XCTAssertTrue(TransformArchivePlan.unwrapsSingleFolder(topLevel: [("Docs", true), ("__MACOSX", true), (".DS_Store", false)]))
        XCTAssertFalse(TransformArchivePlan.unwrapsSingleFolder(topLevel: [("a.txt", false)]))
        XCTAssertFalse(TransformArchivePlan.unwrapsSingleFolder(topLevel: [("Docs", true), ("b.txt", false)]))
        XCTAssertFalse(TransformArchivePlan.unwrapsSingleFolder(topLevel: []))
    }

    func testPasswordFailuresAreRecognised() {
        XCTAssertTrue(TransformArchivePlan.isPasswordFailure("s.txt: Incorrect passphrase: Unknown error: -1"))
        XCTAssertTrue(TransformArchivePlan.isPasswordFailure("Encrypted file is unsupported"))
        XCTAssertFalse(TransformArchivePlan.isPasswordFailure("../x: Path contains '..'"))
    }

    func testExtractBudgetStopsZipBombsAndFullDisks() {
        let gb: Int64 = 1 << 30
        // A 1 MB archive may write 1 GB (the floor), not 200 MB.
        let small = TransformExtractBudget(archiveBytes: 1 << 20, startFree: 100 * gb)
        XCTAssertEqual(small.limit, TransformExtractBudget.floor)
        XCTAssertFalse(small.exceeded(currentFree: 99 * gb + gb / 2))
        XCTAssertTrue(small.exceeded(currentFree: 98 * gb))
        // A large archive is capped at the ceiling, even where the ratio would overflow.
        XCTAssertEqual(TransformExtractBudget(archiveBytes: Int64.max / 2, startFree: 500 * gb).limit, TransformExtractBudget.ceiling)
        XCTAssertEqual(TransformExtractBudget(archiveBytes: 100 << 20, startFree: 500 * gb).limit, 20_000 << 20)
        // The reserve always stays free.
        let tight = TransformExtractBudget(archiveBytes: 10 * gb, startFree: 3 * gb)
        XCTAssertTrue(tight.exceeded(currentFree: gb))
        XCTAssertFalse(tight.exceeded(currentFree: 3 * gb))
    }

    func testPDFPixelSizeUsesDPIAndCapsHugePages() {
        let a4 = TransformPDFPlan.pixelSize(points: 595, 842, dpi: 72)
        XCTAssertEqual(a4.width, 595)
        XCTAssertEqual(a4.height, 842)
        let poster = TransformPDFPlan.pixelSize(points: 7200, 3600, dpi: 110)
        XCTAssertEqual(poster.width, TransformPDFPlan.maxPixels)
        XCTAssertEqual(poster.height, TransformPDFPlan.maxPixels / 2)
    }

    func testTrimAndGIFPlans() {
        XCTAssertEqual(TransformVideoPlan.trimDuration(seconds: 10, videoDuration: 42), 10)
        XCTAssertNil(TransformVideoPlan.trimDuration(seconds: 30, videoDuration: 30))
        XCTAssertEqual(TransformGIFPlan.frameTimes(duration: 1, fps: 10).count, 10)
        XCTAssertEqual(TransformGIFPlan.frameTimes(duration: 120).count, 150)
        XCTAssertEqual(TransformGIFPlan.frameTimes(duration: 0.05).count, 1)
        XCTAssertEqual(TransformGIFPlan.frameTimes(duration: 0), [])
    }

    func testBackgroundRemovalKeepsOnlyRGBColorSpaces() {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        XCTAssertEqual(TransformColorSpacePlan.output(for: p3).name, CGColorSpace.displayP3)
        let srgb = CGColorSpace.sRGB
        XCTAssertEqual(TransformColorSpacePlan.output(for: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)).name, srgb)
        XCTAssertEqual(TransformColorSpacePlan.output(for: CGColorSpace(name: CGColorSpace.genericCMYK)).name, srgb)
        XCTAssertEqual(TransformColorSpacePlan.output(for: nil).name, srgb)
    }

    func testWriteFailuresMapToCannotSave() {
        XCTAssertTrue(TransformSaveFailure.isCannotSave([(NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)]))
        XCTAssertTrue(TransformSaveFailure.isCannotSave([(NSCocoaErrorDomain, NSFileWriteNoPermissionError)]))
        XCTAssertTrue(TransformSaveFailure.isCannotSave([(NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError)]))
        XCTAssertTrue(TransformSaveFailure.isCannotSave([("AVFoundationErrorDomain", -11807)]))
        XCTAssertTrue(TransformSaveFailure.isCannotSave([(NSPOSIXErrorDomain, Int(ENOSPC))]))
        XCTAssertFalse(TransformSaveFailure.isCannotSave([("AVFoundationErrorDomain", -11838)]))
        XCTAssertFalse(TransformSaveFailure.isCannotSave([(NSCocoaErrorDomain, NSFileReadNoSuchFileError)]))
        XCTAssertFalse(TransformSaveFailure.isCannotSave([]))
        // An export error that wraps a POSIX "no space" underneath still counts.
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let wrapped = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [NSUnderlyingErrorKey: underlying])
        XCTAssertEqual(TransformSaveFailure.chain(of: wrapped).count, 2)
        XCTAssertTrue(TransformSaveFailure.isCannotSave(TransformSaveFailure.chain(of: wrapped)))
        XCTAssertFalse(TransformSaveFailure.isCannotSave(TransformSaveFailure.chain(of: NSError(domain: "AVFoundationErrorDomain", code: -11800))))
    }

    func testZipEntryNamesAreUniqueIgnoringCase() {
        let urls = ["/a/Report.pdf", "/b/report.pdf", "/c/Report.pdf", "/d/Docs", "/e/Docs"].map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(TransformZipPlan.entryNames(urls), ["Report.pdf", "report 2.pdf", "Report 3.pdf", "Docs", "Docs 2"])
    }

    func testJobQueueRunsAtMostLimitInOrder() {
        var queue = TransformJobQueue<Int>(limit: 2)
        for job in 1...4 { queue.enqueue(job) }
        XCTAssertEqual(queue.startable(), [1, 2])
        XCTAssertEqual(queue.startable(), [])
        XCTAssertEqual(queue.removePending { $0 == 3 }, [3])
        queue.finished()
        XCTAssertEqual(queue.startable(), [4])
        XCTAssertEqual(queue.running, 2)
        queue.finished(); queue.finished(); queue.finished()
        XCTAssertEqual(queue.running, 0)
        XCTAssertEqual(TransformJobQueue<Int>(limit: 0).limit, 1)
    }
}
