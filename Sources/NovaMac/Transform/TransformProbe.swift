#if DEBUG
import AVFoundation
import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Debug-only check: `Nova --transform-selftest <folder>` generates images, PDFs, a video and a folder,
/// runs every shelf transform on them for real and verifies the outputs. Prints PASS/FAIL lines and exits.
@MainActor enum TransformProbe {
    static var requested: Bool { CommandLine.arguments.contains("--transform-selftest") }

    static func run(into folder: URL) {
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { @MainActor in
            let failures = await check(folder)
            print(failures == 0 ? "TRANSFORM OK" : "TRANSFORM FAILED \(failures)")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// Works in a new uniquely named folder inside `parent`; nothing already there is touched or removed.
    private static func check(_ parent: URL) async -> Int {
        let manager = FileManager.default
        let folder = parent.appendingPathComponent("NovaTransformProbe-\(UUID().uuidString)", isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            print("FAIL folder", String(describing: error))
            return 1
        }
        print("folder:", folder.path)
        var failures = 0
        func expect(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail)
            if !ok { failures += 1 }
        }
        func run(_ action: TransformAction, _ sources: [URL], quality: TransformQuality = .high) async -> Result<URL, Error> {
            do {
                let url = try await FileTransforms.run(.init(action: action, sources: sources, quality: quality, archiveName: "Archive")) { _ in }
                return .success(url)
            } catch {
                return .failure(error)
            }
        }
        print("writable:", FileTransforms.writableImageFormats.map(\.rawValue).joined(separator: ","))

        // Images
        let photo = folder.appendingPathComponent("Photo.png")
        let cutout = folder.appendingPathComponent("Cutout.png")
        writePNG(drawing(width: 2400, height: 1600, transparent: false), to: photo)
        writePNG(drawing(width: 800, height: 600, transparent: true), to: cutout)
        for format in FileTransforms.writableImageFormats where format != .png {
            if case .success(let url) = await run(.convert(format), [photo]) {
                let source = CGImageSourceCreateWithURL(url as CFURL, nil)
                expect("convert \(format.rawValue)", source.flatMap { CGImageSourceGetType($0) as String? } == format.type.identifier,
                       url.lastPathComponent)
            } else {
                expect("convert \(format.rawValue)", false)
            }
        }
        if case .success(let second) = await run(.convert(.jpeg), [photo]) {
            expect("collision name", second.lastPathComponent == "Photo-nova 2.jpg", second.lastPathComponent)
        }
        if case .success(let jpeg) = await run(.convert(.jpeg), [cutout]), let image = image(jpeg) {
            expect("alpha flattened to jpeg", image.alphaInfo == .none || image.alphaInfo == .noneSkipLast || image.alphaInfo == .noneSkipFirst)
        }
        let big = await run(.convert(.jpeg), [photo], quality: .high)
        let small = await run(.convert(.jpeg), [photo], quality: .low)
        if case .success(let high) = big, case .success(let low) = small {
            expect("quality lowers size", size(low) < size(high), "\(size(high)) > \(size(low))")
        }
        if case .success(let resized) = await run(.resize(.max1280), [photo]), let image = image(resized) {
            expect("resize 1280", image.width == 1280 && image.height == 853 && resized.pathExtension == "png", "\(image.width)x\(image.height)")
        } else {
            expect("resize 1280", false)
        }
        if case .failure(let error) = await run(.resize(.max1920), [cutout]) {
            expect("resize small refused", (error as? TransformError) == .alreadySmall)
        } else {
            expect("resize small refused", false)
        }
        switch await run(.removeBackground, [photo]) {
        case .success(let url):
            expect("background removal", image(url)?.alphaInfo != CGImageAlphaInfo.none, url.lastPathComponent)
        case .failure(let error):
            // A synthetic picture may have no subject; it must fail cleanly, not crash.
            expect("background removal ran", (error as? TransformError) == .noSubject, String(describing: error))
        }

        // A grayscale source renders into sRGB rather than failing in its own color space.
        let gray = folder.appendingPathComponent("Gray.png")
        writePNG(grayscale(drawing(width: 1200, height: 800, transparent: false)), to: gray)
        switch await run(.removeBackground, [gray]) {
        case .success(let url):
            expect("background removal gray", image(url)?.colorSpace?.model == .rgb, url.lastPathComponent)
        case .failure(let error):
            expect("background removal gray", (error as? TransformError) == .noSubject, String(describing: error))
        }

        // PDF
        let pdfA = folder.appendingPathComponent("A.pdf")
        let pdfB = folder.appendingPathComponent("B.pdf")
        writePDF(pages: 2, to: pdfA)
        writePDF(pages: 3, to: pdfB)
        if case .success(let merged) = await run(.mergePDF, [pdfA, pdfB]) {
            expect("pdf merge", PDFDocument(url: merged)?.pageCount == 5, merged.lastPathComponent)
        } else {
            expect("pdf merge", false)
        }
        switch await run(.compressPDF, [pdfB]) {
        case .success(let compressed):
            expect("pdf compress", PDFDocument(url: compressed)?.pageCount == 3 && size(compressed) < size(pdfB),
                   "\(size(pdfB)) -> \(size(compressed))")
        case .failure(let error):
            expect("pdf compress", false, String(describing: error))
        }

        // Zip
        let docs = folder.appendingPathComponent("Docs", isDirectory: true)
        try? manager.createDirectory(at: docs, withIntermediateDirectories: true)
        try? Data("hello".utf8).write(to: docs.appendingPathComponent("a.txt"))
        try? Data("world".utf8).write(to: docs.appendingPathComponent("b.txt"))
        if case .success(let zip) = await run(.zip, [docs]) {
            expect("zip folder", isZip(zip) && zip.lastPathComponent == "Docs-nova.zip", zip.lastPathComponent)
        } else {
            expect("zip folder", false)
        }
        if case .success(let zip) = await run(.zip, [pdfA, pdfB, docs]) {
            expect("zip several", isZip(zip) && zip.lastPathComponent == "Archive-nova.zip", zip.lastPathComponent)
            // The staging folder holds links only: the archive must carry the real bytes.
            let unpacked = folder.appendingPathComponent("Unpacked", isDirectory: true)
            let extracted = extract(zip, to: unpacked)
            let archive = unpacked.appendingPathComponent("Archive", isDirectory: true)
            func same(_ name: String, _ source: URL) -> Bool {
                let copy = archive.appendingPathComponent(name)
                let isLink = (try? copy.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                return !isLink && (try? Data(contentsOf: copy)) == (try? Data(contentsOf: source))
            }
            expect("zip several contents", extracted && same("A.pdf", pdfA) && same("B.pdf", pdfB)
                   && same("Docs/a.txt", docs.appendingPathComponent("a.txt")) && same("Docs/b.txt", docs.appendingPathComponent("b.txt")),
                   "\(size(pdfA)) + \(size(pdfB)) bytes")
            try? manager.removeItem(at: unpacked)
        } else {
            expect("zip several", false)
        }

        // Extract: archives built with the system's own tools, then opened by the shelf's Extract.
        func tool(_ path: String, _ arguments: [String], in directory: URL) -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }
        func text(_ url: URL) -> String? { (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) } }
        let archives = folder.appendingPathComponent("Archives", isDirectory: true)
        try? manager.createDirectory(at: archives, withIntermediateDirectories: true)
        let docsZip = archives.appendingPathComponent("Docs.zip")
        let pairTarGz = archives.appendingPathComponent("Pair.tar.gz")
        let docs7z = archives.appendingPathComponent("Docs.7z")
        _ = tool("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", docs.path, docsZip.path], in: folder)
        _ = tool("/usr/bin/tar", ["-czf", pairTarGz.path, "-C", docs.path, "a.txt", "b.txt"], in: folder)
        _ = tool("/usr/bin/tar", ["--format", "7zip", "-cf", docs7z.path, "-C", folder.path, "Docs"], in: folder)
        for (archive, expected) in [(docsZip, "Docs-nova"), (docs7z, "Docs-nova 2")] {
            switch await run(.extract, [archive]) {
            case .success(let url):
                // One top-level folder is unwrapped: no "Docs-nova/Docs/" nesting, and Finder's __MACOSX is left out.
                let names = Set((try? manager.contentsOfDirectory(atPath: url.path)) ?? [])
                expect("extract \(archive.pathExtension)", url.lastPathComponent == expected && names == ["a.txt", "b.txt"]
                       && text(url.appendingPathComponent("a.txt")) == "hello", "\(url.lastPathComponent) \(names.sorted())")
            case .failure(let error):
                expect("extract \(archive.pathExtension)", false, String(describing: error))
            }
        }
        switch await run(.extract, [pairTarGz]) {
        case .success(let url):
            let names = Set((try? manager.contentsOfDirectory(atPath: url.path)) ?? [])
            expect("extract tar.gz", url.lastPathComponent == "Pair-nova" && names == ["a.txt", "b.txt"], names.sorted().joined(separator: ","))
        case .failure(let error):
            expect("extract tar.gz", false, String(describing: error))
        }
        // Hostile archives: a ".." entry, a link leaving the folder, a password. Nothing may land anywhere.
        let hostile = archives.appendingPathComponent("Hostile", isDirectory: true)
        let linkFolder = hostile.appendingPathComponent("L", isDirectory: true)
        try? manager.createDirectory(at: linkFolder, withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: hostile.appendingPathComponent("ok.txt"))
        try? manager.createSymbolicLink(atPath: linkFolder.appendingPathComponent("out").path, withDestinationPath: "/etc")
        let escape = archives.appendingPathComponent("Escape.zip")
        let link = archives.appendingPathComponent("Link.zip")
        let locked = archives.appendingPathComponent("Locked.zip")
        _ = tool("/usr/bin/tar", ["--format", "zip", "-P", "-s", ",^ok.txt$,../escaped.txt,", "-cf", escape.path, "ok.txt"], in: hostile)
        _ = tool("/usr/bin/tar", ["--format", "zip", "-cf", link.path, "L"], in: hostile)
        _ = tool("/usr/bin/zip", ["-q", "-P", "nova", locked.path, "ok.txt"], in: hostile)
        let beforeHostile = Set((try? manager.contentsOfDirectory(atPath: archives.path)) ?? [])
        for (archive, wanted) in [(escape, TransformError.unsupported), (link, .unsupported), (locked, .encrypted)] {
            let result = await run(.extract, [archive])
            if case .failure(let error) = result {
                expect("extract refuses \(archive.lastPathComponent)", (error as? TransformError) == wanted, String(describing: error))
            } else {
                expect("extract refuses \(archive.lastPathComponent)", false, "extracted")
            }
        }
        let afterHostile = Set((try? manager.contentsOfDirectory(atPath: archives.path)) ?? [])
        expect("extract leaves nothing behind", beforeHostile == afterHostile
               && !manager.fileExists(atPath: folder.appendingPathComponent("escaped.txt").path),
               afterHostile.subtracting(beforeHostile).sorted().joined(separator: ","))

        // Video
        let movie = folder.appendingPathComponent("Clip.mov")
        do {
            try await writeMovie(to: movie, seconds: 12)
            expect("movie generated", manager.fileExists(atPath: movie.path))
        } catch {
            expect("movie generated", false, String(describing: error))
        }
        switch await run(.trimVideo(seconds: 10), [movie]) {
        case .success(let url):
            let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            expect("trim 10 s", abs(duration - 10) < 0.6, String(format: "%.2f s", duration))
        case .failure(let error):
            expect("trim 10 s", false, String(describing: error))
        }
        if case .failure(let error) = await run(.trimVideo(seconds: 30), [movie]) {
            expect("trim longer refused", (error as? TransformError) == .alreadyShort)
        }
        switch await run(.gif, [movie]) {
        case .success(let url):
            let frames = CGImageSourceCreateWithURL(url as CFURL, nil).map(CGImageSourceGetCount) ?? 0
            expect("gif", frames >= 100, "\(frames) frames")
        case .failure(let error):
            expect("gif", false, String(describing: error))
        }
        switch await run(.convertVideo(.mp4), [movie]) {
        case .success(let url):
            let asset = AVURLAsset(url: url)
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? nil
            expect("mov to mp4", url.pathExtension == "mp4" && abs(duration - 12) < 0.6 && type?.conforms(to: .mpeg4Movie) == true,
                   String(format: "%.2f s", duration))
        case .failure(let error):
            expect("mov to mp4", false, String(describing: error))
        }
        switch await run(.compressVideo(.p720), [movie]) {
        case .success(let url):
            let tracks = (try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).count) ?? 0
            expect("video compress", tracks == 1, "\(size(movie)) -> \(size(url))")
        case .failure(let error):
            // An already tiny clip may not shrink; that must be reported, never kept as a "smaller" file.
            expect("video compress honest", (error as? TransformError) == .notSmaller, String(describing: error))
        }

        // Cancellation leaves no output behind.
        let before = Set((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])
        let task = Task { await run(.gif, [movie]) }
        task.cancel()
        let cancelled = await task.value
        let after = Set((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])
        if case .failure(let error) = cancelled {
            expect("cancel", error is CancellationError && before == after, String(describing: error))
        } else {
            expect("cancel", false, "finished")
        }
        return failures
    }

    // MARK: Fixtures

    /// `grain` adds photo-like noise so the image does not compress to almost nothing, like a scan.
    private static func drawing(width: Int, height: Int, transparent: Bool, grain: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        if !transparent {
            for row in 0..<16 {
                context.setFillColor(CGColor(red: 0.55 + CGFloat(row) * 0.02, green: 0.7, blue: 0.85, alpha: 1))
                context.fill(CGRect(x: 0, y: h * CGFloat(row) / 16, width: w, height: h / 16 + 1))
            }
            context.setFillColor(CGColor(red: 0.3, green: 0.55, blue: 0.25, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.25))
        }
        // A rounded "figure" in the middle.
        context.setFillColor(CGColor(red: 0.85, green: 0.3, blue: 0.2, alpha: 1))
        context.fillEllipse(in: CGRect(x: w * 0.42, y: h * 0.55, width: w * 0.16, height: w * 0.16))
        context.fill(CGRect(x: w * 0.40, y: h * 0.2, width: w * 0.2, height: h * 0.36))
        if grain {
            var generator = SystemRandomNumberGenerator()
            for _ in 0..<(width * height / 20) {
                context.setFillColor(CGColor(gray: CGFloat.random(in: 0...1, using: &generator), alpha: 0.5))
                context.fill(CGRect(x: Int.random(in: 0..<width, using: &generator), y: Int.random(in: 0..<height, using: &generator),
                                    width: 2, height: 2))
            }
        }
        return context.makeImage()!
    }

    private static func grayscale(_ image: CGImage) -> CGImage {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()!
    }

    private static func writePNG(_ image: CGImage, to url: URL) {
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    private static func writePDF(pages: Int, to url: URL) {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = CGContext(url as CFURL, mediaBox: &box, nil)!
        let photo = drawing(width: 2400, height: 1600, transparent: false, grain: true)
        for page in 0..<pages {
            context.beginPage(mediaBox: &box)
            context.draw(photo, in: CGRect(x: 40, y: 300, width: 515, height: 343))
            let text = NSAttributedString(string: "Nova \(page + 1)", attributes: [.font: NSFont.systemFont(ofSize: 36)])
            let line = CTLineCreateWithAttributedString(text)
            context.textPosition = CGPoint(x: 40, y: 200)
            CTLineDraw(line, context)
            context.endPage()
        }
        context.closePDF()
    }

    private static func writeMovie(to url: URL, seconds: Int, codec: AVVideoCodecType = .h264) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: codec,
                                                                           AVVideoWidthKey: 640, AVVideoHeightKey: 480])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 480])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let fps: Int32 = 15
        for frame in 0..<(seconds * Int(fps)) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            guard let pool = adaptor.pixelBufferPool else { break }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { break }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer),
               let context = CGContext(data: base, width: 640, height: 480, bitsPerComponent: 8,
                                       bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                context.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.4, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
                context.setFillColor(CGColor(red: 1, green: 0.6, blue: 0.1, alpha: 1))
                context.fillEllipse(in: CGRect(x: CGFloat(frame * 3 % 560), y: 200, width: 80, height: 80))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
        }
        input.markAsFinished()
        // Polled: the async `finishWriting()` overlay resumed twice in this probe on macOS 26.
        writer.finishWriting {}
        while writer.status == .writing { try await Task.sleep(for: .milliseconds(20)) }
        if writer.status != .completed { throw writer.error ?? TransformError.failed }
    }

    private static func image(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    private static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    private static func extract(_ zip: URL, to folder: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, folder.path]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func isZip(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x50, 0x4B, 0x03, 0x04])
    }
}

/// Debug-only check of the shelf path the Convert chips take: `Nova --shelf-transform-e2e <folder>` puts real
/// PNGs on a disposable shelf, calls exactly what a chip calls (`ShelfTransformer.runOnShelf`), waits for the
/// tile state and checks the "-nova" file on disk, including a read-only source folder that must fall back.
@MainActor enum ShelfFlowProbe {
    static let flag = "--shelf-transform-e2e"
    static var requested: Bool { CommandLine.arguments.contains(flag) }

    static func run(into parent: URL) {
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { @MainActor in
            let failures = await check(parent)
            print(failures == 0 ? "SHELF FLOW OK" : "SHELF FLOW FAILED \(failures)")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static func check(_ parent: URL) async -> Int {
        let manager = FileManager.default
        let folder = parent.appendingPathComponent("NovaShelfFlow-\(UUID().uuidString)", isDirectory: true)
        let sources = folder.appendingPathComponent("Sources", isDirectory: true)
        let locked = folder.appendingPathComponent("Locked", isDirectory: true)
        let fallback = folder.appendingPathComponent("Fallback", isDirectory: true)
        do {
            for path in [sources, locked, fallback] { try manager.createDirectory(at: path, withIntermediateDirectories: true) }
        } catch {
            print("FAIL folder", String(describing: error))
            return 1
        }
        print("folder:", folder.path)
        var failures = 0
        func expect(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail)
            if !ok { failures += 1 }
        }

        let photo = sources.appendingPathComponent("Photo.png")
        let second = sources.appendingPathComponent("Second.png")
        let guarded = locked.appendingPathComponent("Guarded.png")
        TransformProbe.writeTestPNG(width: 2400, height: 1600, to: photo)
        TransformProbe.writeTestPNG(width: 1600, height: 1200, to: second)
        TransformProbe.writeTestPNG(width: 1200, height: 800, to: guarded)
        // The read-only folder stands in for a privacy-protected one such as Desktop.
        _ = try? manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { _ = try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let store = ShelfStore(url: folder.appendingPathComponent("shelf.json"))
        let previousStore = ShelfStore.shared
        ShelfStore.shared = store
        defer { ShelfStore.shared = previousStore }
        let transformer = ShelfTransformer.shared
        transformer.fallbackFolders = [fallback]
        defer { transformer.fallbackFolders = ShelfTransformer.defaultFallbackFolders }

        // 1. A file dropped on the Convert target: selected, grid open, JPEG chip.
        let added = store.add([photo])
        store.openActions(selecting: Set(added.map(\.id)))
        expect("drop selects and opens grid", store.actionsOpen && store.selection == Set(added.map(\.id)))
        let groups = TransformIntent.groups(for: transformer.actions(for: store.transformTargets))
        expect("image tiles offered", groups.first?.intent == .format && groups.first?.actions.contains(.convert(.jpeg)) == true)
        expect("png source hides png", groups.first?.actions.contains(.convert(.png)) == false)
        expect("png to png refused", transformer.runOnShelf(.convert(.png)) == 0)
        let started = Date()
        expect("jpeg chip starts", transformer.runOnShelf(.convert(.jpeg)) == 1)
        let jpeg = sources.appendingPathComponent("Photo-nova.jpg")
        expect("jpeg tile done", await settle(added[0].id) == .done(relocatedTo: nil), describe(added[0].id))
        expect("jpeg next to source", manager.fileExists(atPath: jpeg.path), jpeg.lastPathComponent)
        expect("jpeg joins shelf", store.items.contains { $0.url.standardizedFileURL.path == jpeg.standardizedFileURL.path })
        let run = ShelfConvertRun(action: .convert(.jpeg), items: added.map(\.id), started: started)
        let outcome = transformer.outcome(of: run, items: store.items)
        expect("result row has output", outcome?.outputs.map(\.lastPathComponent) == ["Photo-nova.jpg"] && outcome?.failures.isEmpty == true
               && (outcome?.sourceBytes ?? 0) > 0 && (outcome?.outputBytes ?? 0) > 0, String(describing: outcome))
        expect("summary finished", transformer.summary(of: run).isFinished && transformer.summary(of: run).done == 1)

        // 2. Nothing selected: a chip acts on every file that takes it.
        store.add([second])
        store.selection = []
        let images = store.items.filter { transformer.kind(of: $0) == .image }
        expect("resize chip on all", images.count == 3 && transformer.runOnShelf(.resize(.max1280)) == images.count, "\(images.count)")
        for item in images { _ = await settle(item.id) }
        expect("resize outputs", manager.fileExists(atPath: sources.appendingPathComponent("Photo-nova.png").path)
               && manager.fileExists(atPath: sources.appendingPathComponent("Second-nova.png").path))

        // 3. Zip over a selection of two.
        store.selection = Set(images.prefix(2).map(\.id))
        expect("zip chip starts", transformer.runOnShelf(.zip) == 2)
        _ = await settle(images[0].id)
        let zipped = (try? manager.contentsOfDirectory(atPath: sources.path))?.contains { $0.hasSuffix(".zip") } == true
        expect("zip output", zipped)

        // 4. Source folder refuses the write: the result lands in the fallback and the tile says where.
        let guardedItem = store.add([guarded])
        store.selection = Set(guardedItem.map(\.id))
        let guardedStart = Date()
        expect("guarded chip starts", transformer.runOnShelf(.convert(.jpeg)) == 1)
        let phase = await settle(guardedItem[0].id)
        let moved = fallback.appendingPathComponent("Guarded-nova.jpg")
        expect("guarded relocated", phase == .done(relocatedTo: fallback.standardizedFileURL), describe(guardedItem[0].id))
        expect("guarded in fallback", manager.fileExists(atPath: moved.path))
        expect("nothing in locked folder", !manager.fileExists(atPath: locked.appendingPathComponent("Guarded-nova.jpg").path))
        // The folder label outlives the tile badge (a notch closed past the 8 s still shows it on reopen).
        transformer.probeClearBadges()
        let guardedRun = ShelfConvertRun(action: .convert(.jpeg), items: guardedItem.map(\.id), started: guardedStart)
        expect("relocation kept after badge", transformer.outcome(of: guardedRun, items: store.items)?.relocatedTo
               == fallback.standardizedFileURL, String(describing: transformer.outcome(of: guardedRun, items: store.items)))

        // 5. Every folder refuses: the tile shows the save error.
        transformer.fallbackFolders = []
        store.selection = Set(guardedItem.map(\.id))
        transformer.dismiss(guardedItem[0])
        let refusedStart = Date()
        expect("refused chip starts", transformer.runOnShelf(.convert(.jpeg)) == 1)
        let refusedPhase = await settle(guardedItem[0].id)
        expect("refused shows cannot save", refusedPhase == .failed(.cannotSave), describe(guardedItem[0].id))
        transformer.probeClearBadges()
        let refusedRun = ShelfConvertRun(action: .convert(.jpeg), items: guardedItem.map(\.id), started: refusedStart)
        let refusedOutcome = transformer.outcome(of: refusedRun, items: store.items)
        expect("failure kept after badge", transformer.itemState(guardedItem[0].id, startedAt: refusedStart) == .failed
               && refusedOutcome?.failures == [.cannotSave] && refusedOutcome?.outputs.isEmpty == true,
               String(describing: refusedOutcome))
        expect("older run unaffected", transformer.itemState(guardedItem[0].id, startedAt: Date()) == .cancelled)

        // 6. A busy or unrelated selection starts nothing (the chip nudges instead of closing).
        store.selection = Set(store.items.filter { $0.url.pathExtension == "zip" }.map(\.id))
        expect("video chip on zip refused", transformer.runOnShelf(.gif) == 0)
        let zipItems = store.items.filter { $0.url.pathExtension == "zip" }
        expect("zip offers extract", transformer.actions(for: zipItems).first == .extract)
        expect("extract chip starts", transformer.runOnShelf(.extract) == zipItems.count)
        if let zipItem = zipItems.first {
            let extracted = await settle(zipItem.id)
            let expected = TransformArchivePlan.base(of: zipItem.url.lastPathComponent) + TransformOutputName.suffix
            let folders = (try? manager.contentsOfDirectory(atPath: sources.path))?.filter { $0.hasPrefix(expected) } ?? []
            expect("extract output", extracted == .done(relocatedTo: nil) && !folders.isEmpty, describe(zipItem.id) + " \(folders)")
        }

        // 7. A ProRes clip cannot be rewrapped into MP4: the tile says it re-encodes, and the result is H.264/HEVC.
        let prores = sources.appendingPathComponent("Master.mov")
        do {
            try await TransformProbe.writeTestMovie(to: prores, seconds: 2, codec: .proRes422)
        } catch {
            expect("prores clip written", false, String(describing: error))
            return failures
        }
        expect("prores passthrough to mp4 refused", !(await FileTransforms.rewrapsWithoutEncoding(prores, to: .mp4)))
        expect("prores passthrough to mov kept", await FileTransforms.rewrapsWithoutEncoding(prores, to: .mov))
        let proresItem = store.add([prores])
        _ = transformer.source(of: proresItem[0])
        var labelled = false
        for _ in 0..<50 where !labelled {
            labelled = transformer.reencodes(.convertVideo(.mp4), items: proresItem)
            if !labelled { try? await Task.sleep(for: .milliseconds(100)) }
        }
        expect("prores mp4 tile says re-encode", labelled && !transformer.reencodes(.convertVideo(.mov), items: proresItem))
        store.selection = Set(proresItem.map(\.id))
        expect("prores mp4 chip starts", transformer.runOnShelf(.convertVideo(.mp4)) == 1)
        let proresPhase = await settle(proresItem[0].id)
        let mp4 = sources.appendingPathComponent("Master-nova.mp4")
        let codecs = ((try? await AVURLAsset(url: mp4).loadTracks(withMediaType: .video)) ?? []).first
        let formats = (try? await codecs?.load(.formatDescriptions)) ?? []
        let subtype = formats.first.map(CMFormatDescriptionGetMediaSubType)
        expect("prores re-encoded to mp4", proresPhase == .done(relocatedTo: nil) && manager.fileExists(atPath: mp4.path)
               && (subtype == kCMVideoCodecType_H264 || subtype == kCMVideoCodecType_HEVC), describe(proresItem[0].id))
        return failures
    }

    /// Waits until the item's job leaves the running state; nil after 30 s.
    private static func settle(_ id: UUID) async -> ShelfTransformer.Phase? {
        for _ in 0..<300 {
            switch ShelfTransformer.shared.phases[id] {
            case .running?: try? await Task.sleep(for: .milliseconds(100))
            case let other: return other
            }
        }
        return nil
    }

    private static func describe(_ id: UUID) -> String { String(describing: ShelfTransformer.shared.phases[id]) }
}

extension TransformProbe {
    static func writeTestPNG(width: Int, height: Int, to url: URL) {
        writePNG(drawing(width: width, height: height, transparent: false), to: url)
    }

    static func writeTestJPEG(width: Int, height: Int, to url: URL) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, drawing(width: width, height: height, transparent: false),
                                   [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    static func writeTestPDF(pages: Int, to url: URL) { writePDF(pages: pages, to: url) }

    static func writeTestMovie(to url: URL, seconds: Int, codec: AVVideoCodecType) async throws {
        try await writeMovie(to: url, seconds: seconds, codec: codec)
    }

    /// Gallery fixtures: a short clip and a two-page PDF.
    static func writeTestMedia(movie: URL, pdf: URL) async {
        try? await writeMovie(to: movie, seconds: 2)
        writePDF(pages: 2, to: pdf)
    }
}
#endif
