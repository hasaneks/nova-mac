import AVFoundation
import CoreImage
import Foundation
import ImageIO
import PDFKit
import Synchronization
import UniformTypeIdentifiers
import Vision

/// Why a transform produced nothing. Each maps to a short label on the shelf tile.
enum TransformError: Error, Equatable {
    case unreadable, unsupported, locked, encrypted, tooLarge, noSubject, alreadySmall, alreadyShort, notSmaller, cannotSave, failed
}

typealias TransformProgress = @Sendable (Double) -> Void

/// On-device file transforms with official frameworks only (ImageIO, Vision, AVFoundation, PDFKit) and system tools
/// (ditto, zip, bsdtar).
/// Every entry point is nonisolated and async: callers on the main actor await it off the main thread.
/// Results are written to a scratch file first and moved next to the source as "Name-nova.ext" only
/// once complete, so a failed or cancelled run never leaves a partial file behind.
enum FileTransforms {
    struct Request: Sendable {
        var action: TransformAction
        var sources: [URL]
        var quality: TransformQuality
        /// Base name for a zip of several files ("Archive").
        var archiveName: String
        /// Tried in order when the source's folder refuses the result (privacy-protected or read-only).
        var fallbackFolders: [URL] = []
    }

    /// Image formats the running system's ImageIO can write.
    static let writableImageFormats: [TransformImageFormat] = {
        let identifiers = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return TransformImageFormat.writable(identifiers: identifiers)
    }()

    static func run(_ request: Request, progress: @escaping TransformProgress) async throws -> URL {
        guard let first = request.sources.first else { throw TransformError.unsupported }
        let folder = first.deletingLastPathComponent()
        let folders = TransformOutputFolder.candidates(source: folder, fallbacks: request.fallbackFolders) {
            FileManager.default.isWritableFile(atPath: $0.path)
        }
        let base = TransformOutputName.base(of: first, isDirectory: isDirectory(first))
        let quality = request.quality.value
        switch request.action {
        case .convert(let format):
            return try await publish(folders: folders, base: base, fileExtension: format.fileExtension) { output in
                try await offload { cancel in try convertImage(first, to: format, quality: quality, output: output, cancel: cancel) }
            }
        case .resize(let resize):
            let format = try await offload { _ in try resizeFormat(first) }
            return try await publish(folders: folders, base: base, fileExtension: format.fileExtension) { output in
                try await offload { cancel in
                    try resizeImage(first, resize: resize, format: format, quality: quality, output: output, cancel: cancel)
                }
            }
        case .removeBackground:
            return try await publish(folders: folders, base: base, fileExtension: "png") { output in
                try await offload { cancel in try removeBackground(first, output: output, cancel: cancel) }
            }
        case .convertVideo(let container):
            // Rewraps the same streams when the target container takes them; otherwise (ProRes or LPCM into MP4)
            // re-encodes at the highest quality, which the Convert tile says.
            let fileType: AVFileType = container == .mp4 ? .mp4 : .mov
            let preset = await rewrapsWithoutEncoding(first, to: fileType) ? AVAssetExportPresetPassthrough
                : AVAssetExportPresetHighestQuality
            return try await publish(folders: folders, base: base, fileExtension: container.fileExtension) { output in
                try await exportVideo(first, preset: preset, fileType: fileType, trim: nil, output: output, progress: progress)
            }
        case .compressVideo(let preset):
            let name = preset == .p1080 ? AVAssetExportPresetHEVC1920x1080 : AVAssetExportPreset1280x720
            return try await publish(folders: folders, base: base, fileExtension: "mp4") { output in
                try await exportVideo(first, preset: name, fileType: .mp4, trim: nil, output: output, progress: progress)
                try requireSmaller(output, than: first)
            }
        case .trimVideo(let seconds):
            let mp4 = ["mp4", "m4v"].contains(first.pathExtension.lowercased())
            return try await publish(folders: folders, base: base, fileExtension: mp4 ? "mp4" : "mov") { output in
                try await exportVideo(first, preset: AVAssetExportPresetPassthrough, fileType: mp4 ? .mp4 : .mov,
                                      trim: seconds, output: output, progress: progress)
            }
        case .gif:
            return try await publish(folders: folders, base: base, fileExtension: "gif") { output in
                try await makeGIF(first, output: output, progress: progress)
            }
        case .mergePDF:
            let sources = request.sources
            return try await publish(folders: folders, base: base, fileExtension: "pdf") { output in
                try await offload { cancel in try mergePDFs(sources, output: output, progress: progress, cancel: cancel) }
            }
        case .compressPDF:
            return try await publish(folders: folders, base: base, fileExtension: "pdf") { output in
                try await offload { cancel in try compressPDF(first, output: output, progress: progress, cancel: cancel) }
                try requireSmaller(output, than: first)
            }
        case .extract:
            return try await publish(folders: folders, base: TransformArchivePlan.base(of: first.lastPathComponent),
                                     fileExtension: "") { output in
                try await extract(first, output: output)
            }
        case .zip:
            let zipBase = request.sources.count == 1 ? base : request.archiveName
            return try await publish(folders: folders, base: zipBase, fileExtension: "zip") { output in
                try await zip(request.sources, archiveName: request.archiveName, output: output)
            }
        }
    }

    // MARK: Work queue

    /// ImageIO, Vision and PDF work blocks its thread, so it runs here rather than on Swift's cooperative pool.
    /// The shelf runs at most two jobs at once (`ShelfTransformer`), which bounds the threads this queue uses.
    private static let workQueue = DispatchQueue(label: "com.limoncreatif.nova.transform", qos: .userInitiated,
                                                 attributes: .concurrent)

    /// Runs blocking `work` on `workQueue`. Cancelling the awaiting task sets the flag the work polls between steps.
    static func offload<T: Sendable>(_ work: @escaping @Sendable (TransformCancellation) throws -> T) async throws -> T {
        let cancellation = TransformCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                workQueue.async {
                    continuation.resume(with: Result {
                        try cancellation.check()
                        return try work(cancellation)
                    })
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    /// A write that failed for lack of space or permission is "cannot save", not an unsupported file.
    static func saveError(_ error: Error, otherwise fallback: TransformError) -> TransformError {
        TransformSaveFailure.isCannotSave(TransformSaveFailure.chain(of: error)) ? .cannotSave : fallback
    }

    // MARK: Output

    /// Runs `body` against a scratch file, then moves it to the first free "-nova" name in the first folder that
    /// accepts it. A folder refusing for permission (macOS privacy protection on Desktop, Documents, Downloads;
    /// read-only) hands the file on to the next one.
    private static func publish(folders: [URL], base: String, fileExtension: String,
                                _ body: (URL) async throws -> Void) async throws -> URL {
        let manager = FileManager.default
        guard let primary = folders.first else { throw TransformError.cannotSave }
        // Same volume as the destination when possible, so the final move is a rename.
        let scratch: URL
        if let near = try? manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: primary, create: true) {
            scratch = near
        } else {
            scratch = manager.temporaryDirectory.appendingPathComponent("NovaTransform-\(UUID().uuidString)", isDirectory: true)
            do { try manager.createDirectory(at: scratch, withIntermediateDirectories: true) } catch { throw TransformError.cannotSave }
        }
        defer { try? manager.removeItem(at: scratch) }
        let output = scratch.appendingPathComponent("output")
        let temporary = fileExtension.isEmpty ? output : output.appendingPathExtension(fileExtension)
        try await body(temporary)
        try Task.checkCancellation()
        guard manager.fileExists(atPath: temporary.path) else { throw TransformError.failed }
        for (index, folder) in folders.enumerated() {
            // Only the last fallback (Nova's own folder) is created when missing; a source folder that was moved or
            // deleted during the job is skipped, never recreated at its old path.
            switch move(temporary, into: folder, base: base, fileExtension: fileExtension, createIfMissing: index == folders.count - 1) {
            case .success(let target): return target
            case .failure(let failure) where failure.refused: continue
            case .failure: throw TransformError.cannotSave
            }
        }
        throw TransformError.cannotSave
    }

    private struct MoveFailure: Error {
        /// The folder refused for permission; another folder may accept the file.
        let refused: Bool
    }

    private static func move(_ file: URL, into folder: URL, base: String, fileExtension: String,
                             createIfMissing: Bool) -> Result<URL, MoveFailure> {
        let manager = FileManager.default
        if !manager.fileExists(atPath: folder.path) {
            guard createIfMissing else { return .failure(MoveFailure(refused: true)) }
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // Another app may take a name between the check and the move; try the next one.
        for _ in 0..<20 {
            let target = TransformOutputName.url(in: folder, base: base, fileExtension: fileExtension) {
                manager.fileExists(atPath: $0.path)
            }
            do {
                try manager.moveItem(at: file, to: target)
                return .success(target)
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                return .failure(MoveFailure(refused: TransformSaveFailure.isPermission(TransformSaveFailure.chain(of: error))))
            }
        }
        return .failure(MoveFailure(refused: false))
    }

    private static func requireSmaller(_ output: URL, than source: URL) throws {
        let keys: Set<URLResourceKey> = [.fileSizeKey]
        guard let new = try? output.resourceValues(forKeys: keys).fileSize,
              let old = try? source.resourceValues(forKeys: keys).fileSize else { return }
        if new >= old { throw TransformError.notSmaller }
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    // MARK: Images

    private static func imageSource(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { throw TransformError.unreadable }
        return source
    }

    private static func pixelSize(_ source: CGImageSource) -> (width: Int, height: Int, alpha: Bool) {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (properties?[kCGImagePropertyPixelWidth] as? Int ?? 0, properties?[kCGImagePropertyPixelHeight] as? Int ?? 0,
                properties?[kCGImagePropertyHasAlpha] as? Bool ?? false)
    }

    /// Full-size or reduced image with the EXIF orientation applied.
    private static func orientedImage(_ source: CGImageSource, maxPixel: Int) throws -> CGImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw TransformError.unreadable }
        return image
    }

    private static func destination(_ output: URL, format: TransformImageFormat) throws -> CGImageDestination {
        guard FileTransforms.writableImageFormats.contains(format),
              let destination = CGImageDestinationCreateWithURL(output as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw TransformError.unsupported }
        return destination
    }

    private static func properties(_ format: TransformImageFormat, quality: Double) -> [CFString: Any] {
        format.isLossy ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
    }

    private static func convertImage(_ url: URL, to format: TransformImageFormat, quality: Double, output: URL,
                                     cancel: TransformCancellation) throws {
        let source = try imageSource(url)
        try cancel.check()
        let destination = try destination(output, format: format)
        let size = pixelSize(source)
        if format == .jpeg && size.alpha {
            // JPEG has no alpha: transparent areas become white rather than black.
            let image = try orientedImage(source, maxPixel: max(size.width, size.height))
            CGImageDestinationAddImage(destination, try flattened(image), properties(format, quality: quality) as CFDictionary)
        } else {
            // Copies the first frame with its metadata and orientation tag.
            CGImageDestinationAddImageFromSource(destination, source, 0, properties(format, quality: quality) as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw TransformError.failed }
    }

    private static func resizeFormat(_ url: URL) throws -> TransformImageFormat {
        let source = try imageSource(url)
        return TransformImageFormat.resizeOutput(sourceIdentifier: CGImageSourceGetType(source) as String?,
                                                 hasAlpha: pixelSize(source).alpha, writable: writableImageFormats)
    }

    private static func resizeImage(_ url: URL, resize: TransformResize, format: TransformImageFormat, quality: Double, output: URL,
                                    cancel: TransformCancellation) throws {
        let source = try imageSource(url)
        let size = pixelSize(source)
        guard let maxPixel = resize.maxPixel(width: size.width, height: size.height) else { throw TransformError.alreadySmall }
        var image = try orientedImage(source, maxPixel: maxPixel)
        try cancel.check()
        if format == .jpeg && size.alpha { image = try flattened(image) }
        let destination = try destination(output, format: format)
        // Orientation is already applied to the pixels; location and other metadata are not carried over.
        CGImageDestinationAddImage(destination, image, properties(format, quality: quality) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw TransformError.failed }
    }

    private static func flattened(_ image: CGImage) throws -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw TransformError.failed }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        guard let result = context.makeImage() else { throw TransformError.failed }
        return result
    }

    /// Vision's subject lift: every foreground instance kept, the rest transparent, saved as PNG.
    private static func removeBackground(_ url: URL, output: URL, cancel: TransformCancellation) throws {
        let source = try imageSource(url)
        let size = pixelSize(source)
        let image = try orientedImage(source, maxPixel: max(size.width, size.height))
        try cancel.check()
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { throw TransformError.failed }
        try cancel.check()
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { throw TransformError.noSubject }
        let buffer: CVPixelBuffer
        do {
            buffer = try observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false)
        } catch {
            throw TransformError.failed
        }
        let masked = CIImage(cvPixelBuffer: buffer)
        let space = TransformColorSpacePlan.output(for: image.colorSpace)
        guard let result = CIContext().createCGImage(masked, from: masked.extent, format: .RGBA8, colorSpace: space) else {
            throw TransformError.failed
        }
        let destination = try destination(output, format: .png)
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else { throw TransformError.failed }
    }

    // MARK: Video

    /// Whether the file's streams fit `fileType` as they are (H.264/HEVC and AAC into MP4, not ProRes or LPCM).
    static func rewrapsWithoutEncoding(_ url: URL, to fileType: AVFileType) async -> Bool {
        await AVAssetExportSession.compatibility(ofExportPreset: AVAssetExportPresetPassthrough, with: AVURLAsset(url: url),
                                                 outputFileType: fileType)
    }

    /// The containers this video reaches only by re-encoding; read once per file for the Convert tile.
    static func reencodedContainers(_ url: URL) async -> Set<TransformVideoContainer> {
        var result: Set<TransformVideoContainer> = []
        for container in TransformVideoContainer.allCases {
            if !(await rewrapsWithoutEncoding(url, to: container == .mp4 ? .mp4 : .mov)) { result.insert(container) }
        }
        return result
    }

    static func exportVideo(_ url: URL, preset: String, fileType: AVFileType, trim seconds: Int?, output: URL,
                            progress: @escaping TransformProgress) async throws {
        let asset = AVURLAsset(url: url)
        let exportable: Bool
        let duration: CMTime
        do {
            (exportable, duration) = try await asset.load(.isExportable, .duration)
        } catch {
            throw TransformError.unreadable
        }
        guard exportable else { throw TransformError.unsupported }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw TransformError.unsupported }
        if let seconds {
            guard let cut = TransformVideoPlan.trimDuration(seconds: seconds, videoDuration: duration.seconds) else {
                throw TransformError.alreadyShort
            }
            session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: cut, preferredTimescale: 600))
        }
        let observed = ExportObservation(session: session)
        let monitor = Task {
            for await state in observed.session.states(updateInterval: 0.25) {
                if case .exporting(let value) = state { progress(value.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }
        do {
            try await observed.session.export(to: output, as: fileType)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw saveError(error, otherwise: .unsupported)
        }
    }

    /// A short looping GIF from the start of the video: 10 fps, longest side 480 px.
    static func makeGIF(_ url: URL, output: URL, progress: @escaping TransformProgress) async throws {
        let asset = AVURLAsset(url: url)
        let duration: CMTime
        do { duration = try await asset.load(.duration) } catch { throw TransformError.unreadable }
        let times = TransformGIFPlan.frameTimes(duration: duration.seconds)
        guard !times.isEmpty else { throw TransformError.unreadable }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let side = CGFloat(TransformGIFPlan.maxPixel)
        generator.maximumSize = CGSize(width: side, height: side)
        let tolerance = CMTime(seconds: 0.5 / TransformGIFPlan.fps, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, times.count, nil) else {
            throw TransformError.unsupported
        }
        let loop = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(destination, loop)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / TransformGIFPlan.fps]] as CFDictionary
        var written = 0
        for await result in generator.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
            try Task.checkCancellation()
            guard let image = try? result.image else { continue }
            CGImageDestinationAddImage(destination, image, frame)
            written += 1
            progress(Double(written) / Double(times.count))
        }
        try Task.checkCancellation()
        guard written > 0 else { throw TransformError.unreadable }
        guard CGImageDestinationFinalize(destination) else { throw TransformError.failed }
    }

    // MARK: PDF

    private static func mergePDFs(_ urls: [URL], output: URL, progress: TransformProgress, cancel: TransformCancellation) throws {
        let merged = PDFDocument()
        for (index, url) in urls.enumerated() {
            try cancel.check()
            guard let document = PDFDocument(url: url) else { throw TransformError.unreadable }
            guard !document.isLocked else { throw TransformError.locked }
            for page in 0..<document.pageCount {
                guard let copy = document.page(at: page)?.copy() as? PDFPage else { throw TransformError.unreadable }
                merged.insert(copy, at: merged.pageCount)
            }
            progress(Double(index + 1) / Double(urls.count))
        }
        guard merged.pageCount > 0, merged.write(to: output) else { throw TransformError.failed }
    }

    /// Redraws each page as a JPEG at `TransformPDFPlan.dpi`. Text becomes part of the image.
    private static func compressPDF(_ url: URL, output: URL, progress: TransformProgress, cancel: TransformCancellation) throws {
        guard let document = CGPDFDocument(url as CFURL) else { throw TransformError.unreadable }
        guard !document.isEncrypted || document.isUnlocked else { throw TransformError.locked }
        guard document.numberOfPages > 0, let pdf = CGContext(output as CFURL, mediaBox: nil, nil) else { throw TransformError.failed }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for index in 1...document.numberOfPages {
            try cancel.check()
            guard let page = document.page(at: index) else { throw TransformError.unreadable }
            let box = page.getBoxRect(.cropBox)
            let rotated = abs(page.rotationAngle) % 180 == 90
            let display = CGSize(width: rotated ? box.height : box.width, height: rotated ? box.width : box.height)
            let pixels = TransformPDFPlan.pixelSize(points: display.width, display.height)
            guard let bitmap = CGContext(data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw TransformError.failed }
            bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
            bitmap.fill(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
            bitmap.interpolationQuality = .high
            bitmap.scaleBy(x: CGFloat(pixels.width) / display.width, y: CGFloat(pixels.height) / display.height)
            bitmap.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: display), rotate: 0,
                                                        preserveAspectRatio: true))
            bitmap.clip(to: box)
            bitmap.drawPDFPage(page)
            guard let raster = bitmap.makeImage() else { throw TransformError.failed }
            let jpeg = try jpegImage(raster, quality: TransformPDFPlan.jpegQuality)
            var media = CGRect(origin: .zero, size: display)
            pdf.beginPage(mediaBox: &media)
            pdf.draw(jpeg, in: media)
            pdf.endPage()
            progress(Double(index) / Double(document.numberOfPages))
        }
        pdf.closePDF()
    }

    /// Re-reads the encoded JPEG so Quartz embeds the compressed data rather than raw pixels.
    private static func jpegImage(_ image: CGImage, quality: Double) throws -> CGImage {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw TransformError.failed
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(data, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw TransformError.failed }
        return decoded
    }

    // MARK: Zip

    /// One item: `ditto -c -k --sequesterRsrc --keepParent`, as Finder's Compress does.
    /// Several: a staging folder of symbolic links, so the archive opens to one folder without copying any file.
    /// `ditto` stores links as links, so `zip` reads an explicit entry list through them instead.
    static func zip(_ urls: [URL], archiveName: String, output: URL) async throws {
        if urls.count == 1 {
            try await runTool("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, output.path])
            return
        }
        let manager = FileManager.default
        let staging = output.deletingLastPathComponent().appendingPathComponent("staging", isDirectory: true)
        let list = output.deletingLastPathComponent().appendingPathComponent("entries.txt")
        defer {
            try? manager.removeItem(at: staging)
            try? manager.removeItem(at: list)
        }
        try await offload { cancel in
            try stageLinks(urls, archiveName: archiveName, staging: staging, list: list, cancel: cancel)
        }
        try await runTool("/usr/bin/zip", ["-q", "-nw", "-@", output.path], in: staging, input: list)
    }

    /// Links each source into `staging/archiveName` and writes the entry list relative to `staging`.
    /// Directories are walked here without following links inside them; such nested links are left out.
    private static func stageLinks(_ urls: [URL], archiveName: String, staging: URL, list: URL,
                                   cancel: TransformCancellation) throws {
        let manager = FileManager.default
        let folder = staging.appendingPathComponent(archiveName, isDirectory: true)
        var entries = [archiveName]
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for (url, name) in Swift.zip(urls, TransformZipPlan.entryNames(urls)) {
                try cancel.check()
                let target = url.resolvingSymlinksInPath()
                guard manager.fileExists(atPath: target.path) else { throw TransformError.unreadable }
                try manager.createSymbolicLink(at: folder.appendingPathComponent(name), withDestinationURL: target)
                let entry = archiveName + "/" + name
                entries.append(entry)
                guard isDirectory(target) else { continue }
                guard let walker = manager.enumerator(atPath: target.path) else { throw TransformError.unreadable }
                while let relative = walker.nextObject() as? String {
                    try cancel.check()
                    if walker.fileAttributes?[.type] as? FileAttributeType == .typeSymbolicLink { continue }
                    entries.append(entry + "/" + relative)
                }
            }
        } catch let error as CancellationError {
            throw error
        } catch let error as TransformError {
            throw error
        } catch {
            throw TransformError.unreadable
        }
        // The list is one path per line; a name with a line break cannot be listed.
        guard !entries.contains(where: { $0.contains("\n") || $0.contains("\r") }) else { throw TransformError.unsupported }
        do {
            try Data((entries.joined(separator: "\n") + "\n").utf8).write(to: list)
        } catch {
            throw saveError(error, otherwise: .failed)
        }
    }

    // MARK: Extract

    /// `bsdtar -x` into a scratch folder, then the result moves to `output`. bsdtar's defaults refuse absolute paths,
    /// ".." and writing through a link; a dummy passphrase keeps it from prompting, so a locked archive fails instead.
    /// A watchdog stops it when the volume's free space drops past the budget (a zip bomb, or a full disk).
    static func extract(_ archive: URL, output: URL) async throws {
        let manager = FileManager.default
        let scratch = output.deletingLastPathComponent()
        let folder = scratch.appendingPathComponent("extract", isDirectory: true)
        let errors = scratch.appendingPathComponent("errors.txt")
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: errors)
        } catch {
            throw saveError(error, otherwise: .cannotSave)
        }
        defer {
            try? manager.removeItem(at: folder)
            try? manager.removeItem(at: errors)
        }
        let archiveBytes = Int64((try? archive.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let budget = freeSpace(scratch).map { TransformExtractBudget(archiveBytes: archiveBytes, startFree: $0) }
        var overBudget: (@Sendable () -> Bool)?
        if let budget {
            overBudget = { @Sendable in
                guard let free = freeSpace(scratch) else { return false }
                return budget.exceeded(currentFree: free)
            }
        }
        do {
            try await runTool("/usr/bin/tar", ["-x", "-f", archive.path, "-C", folder.path, "--no-same-owner",
                                               "--passphrase", "nova-no-passphrase", "--exclude", "__MACOSX"],
                              errors: errors, overBudget: overBudget)
        } catch TransformError.failed {
            let text = (try? String(contentsOf: errors, encoding: .utf8)) ?? ""
            throw TransformArchivePlan.isPasswordFailure(text) ? TransformError.encrypted : .unsupported
        }
        let result = try await offload { cancel in try extractedResult(folder, cancel: cancel) }
        do {
            try manager.moveItem(at: result, to: output)
        } catch {
            throw saveError(error, otherwise: .failed)
        }
    }

    /// The folder to publish: the archive's single top-level folder, or the whole extraction.
    /// A link pointing outside the extraction fails the run rather than reach elsewhere from the shelf.
    private static func extractedResult(_ folder: URL, cancel: TransformCancellation) throws -> URL {
        let manager = FileManager.default
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        guard let walker = manager.enumerator(atPath: folder.path) else { throw TransformError.failed }
        while let relative = walker.nextObject() as? String {
            try cancel.check()
            guard walker.fileAttributes?[.type] as? FileAttributeType == .typeSymbolicLink else { continue }
            let link = folder.appendingPathComponent(relative)
            guard let destination = try? manager.destinationOfSymbolicLink(atPath: link.path),
                  !destination.hasPrefix("/") else { throw TransformError.unsupported }
            let target = URL(fileURLWithPath: destination, relativeTo: link.deletingLastPathComponent().resolvingSymlinksInPath())
                .standardizedFileURL.path
            guard target == root || target.hasPrefix(root + "/") else { throw TransformError.unsupported }
        }
        let names = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
        let topLevel = names.map { name in
            let values = try? folder.appendingPathComponent(name).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return (name: name, isFolder: values?.isDirectory == true && values?.isSymbolicLink != true)
        }
        guard topLevel.contains(where: { !TransformArchivePlan.ignoredNames.contains($0.name) }) else { throw TransformError.failed }
        guard TransformArchivePlan.unwrapsSingleFolder(topLevel: topLevel),
              let single = topLevel.first(where: { !TransformArchivePlan.ignoredNames.contains($0.name) }) else { return folder }
        return folder.appendingPathComponent(single.name, isDirectory: true)
    }

    private static func freeSpace(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(Int64.init)
    }

    /// Runs a system tool to completion; cancelling the task terminates it. `errors` receives stderr;
    /// `overBudget`, polled twice a second, stops the tool with `tooLarge`.
    private static func runTool(_ path: String, _ arguments: [String], in directory: URL? = nil, input: URL? = nil,
                                errors: URL? = nil, overBudget: (@Sendable () -> Bool)? = nil) async throws {
        let process = SendableProcess()
        process.process.executableURL = URL(fileURLWithPath: path)
        process.process.arguments = arguments
        process.process.currentDirectoryURL = directory
        process.process.standardOutput = FileHandle.nullDevice
        process.process.standardError = FileHandle.nullDevice
        process.process.standardInput = FileHandle.nullDevice
        if let errors, let handle = try? FileHandle(forWritingTo: errors) { process.process.standardError = handle }
        if let input {
            guard let handle = try? FileHandle(forReadingFrom: input) else { throw TransformError.failed }
            process.process.standardInput = handle
        }
        let stopped = TransformCancellation()
        let watchdog = overBudget.map { check in
            Task.detached {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    if !Task.isCancelled, check() {
                        stopped.cancel()
                        process.terminate()
                        return
                    }
                }
            }
        }
        defer { watchdog?.cancel() }
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                process.process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try process.process.run() } catch { continuation.resume(throwing: TransformError.failed) }
            }
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()
        if stopped.isCancelled { throw TransformError.tooLarge }
        guard status == 0 else { throw TransformError.failed }
    }
}

/// The export runs in this task while a second task reads its state stream, the pairing AVFoundation documents.
private final class ExportObservation: @unchecked Sendable {
    let session: AVAssetExportSession
    init(session: AVAssetExportSession) { self.session = session }
}

/// Set when the task awaiting blocking work is cancelled; the work checks it between steps.
final class TransformCancellation: Sendable {
    private let flag = Mutex(false)
    func cancel() { flag.withLock { $0 = true } }
    var isCancelled: Bool { flag.withLock { $0 } }
    func check() throws { if isCancelled { throw CancellationError() } }
}

/// `Process` is used from the cancellation handler only to terminate it, which Foundation allows from any thread.
private final class SendableProcess: @unchecked Sendable {
    let process = Process()
    func terminate() { if process.isRunning { process.terminate() } }
}
