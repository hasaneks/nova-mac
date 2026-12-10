import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import CryptoKit

struct DecodedMusicArtwork: @unchecked Sendable {
    // Immutable, normalized sRGB pixels are the only CoreGraphics object crossing executors.
    let image: CGImage
    let pngData: Data
}
enum MusicArtworkError: Error, Equatable { case invalidURL, oversized, invalidImage, unavailable }
typealias MusicArtworkFetch = @Sendable (URL) async throws -> Data

/// One provider resolves artwork for all cards/notch surfaces. No disk or user credential cache.
actor MusicArtworkStore {
    static let maximumSourceBytes = 2 * 1024 * 1024
    static let maximumPixels = 16_000_000.0
    static let maximumDimension = 256
    private let fetch: MusicArtworkFetch
    private var cache: [(String, DecodedMusicArtwork)] = []
    private var urls: [(URL, Date, DecodedMusicArtwork)] = []
    init(fetch: @escaping MusicArtworkFetch = MusicArtworkHTTP.fetch) { self.fetch = fetch }

    func fromData(_ data: Data) throws -> DecodedMusicArtwork {
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= Self.maximumSourceBytes else { throw MusicArtworkError.oversized }
        let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let value = cache.first(where: { $0.0 == key })?.1 { return value }
        let value = try Self.decode(data)
        try Task.checkCancellation()
        cache.append((key, value)); if cache.count > 4 { cache.removeFirst() }
        return value
    }
    func fromURL(_ url: URL) async throws -> DecodedMusicArtwork {
        guard Self.safeURL(url) else { throw MusicArtworkError.invalidURL }
        if let cached = urls.first(where: { $0.0 == url && Date().timeIntervalSince($0.1) < 300 })?.2 { return cached }
        let data = try await fetch(url)
        try Task.checkCancellation()
        let value = try fromData(data)
        urls.removeAll { $0.0 == url }; urls.append((url, Date(), value)); if urls.count > 4 { urls.removeFirst() }
        return value
    }
    func clear() { cache.removeAll(); urls.removeAll() }
    static func safeURL(_ url: URL) -> Bool {
        url.absoluteString.utf8.count <= 4096 && url.scheme?.lowercased() == "https" &&
            url.host?.isEmpty == false && url.user == nil && url.password == nil && url.fragment == nil
    }
    private static func decode(_ data: Data) throws -> DecodedMusicArtwork {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1, let rawType = CGImageSourceGetType(source),
              let type = UTType(rawType as String), [UTType.png, .jpeg, .heic, .webP, .gif].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { throw MusicArtworkError.invalidImage }
        let w = width.doubleValue, h = height.doubleValue
        guard w.isFinite, h.isFinite, w >= 1, h >= 1, w <= 8192, h <= 8192, w * h <= maximumPixels,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumDimension, kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary), thumbnail.width <= maximumDimension, thumbnail.height <= maximumDimension,
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: thumbnail.width, height: thumbnail.height, bitsPerComponent: 8,
                 bytesPerRow: thumbnail.width * 4, space: color, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw MusicArtworkError.invalidImage }
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: thumbnail.width, height: thumbnail.height))
        guard let image = context.makeImage(), image.bytesPerRow * image.height <= maximumDimension * maximumDimension * 4 else { throw MusicArtworkError.invalidImage }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, UTType.png.identifier as CFString, 1, nil) else { throw MusicArtworkError.invalidImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), encoded.length <= 512 * 1024 else { throw MusicArtworkError.oversized }
        return DecodedMusicArtwork(image: image, pngData: encoded as Data)
    }
}

private enum MusicArtworkHTTP {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil; configuration.httpCookieStorage = nil; configuration.urlCredentialStorage = nil; configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 6; configuration.timeoutIntervalForResource = 8
        return URLSession(configuration: configuration, delegate: MusicArtworkRedirectPolicy(), delegateQueue: nil)
    }()
    static let fetch: MusicArtworkFetch = { url in
        guard MusicArtworkStore.safeURL(url) else { throw MusicArtworkError.invalidURL }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              let finalURL = response.url, MusicArtworkStore.safeURL(finalURL),
              response.expectedContentLength <= MusicArtworkStore.maximumSourceBytes else { throw MusicArtworkError.unavailable }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < MusicArtworkStore.maximumSourceBytes else { throw MusicArtworkError.oversized }
            data.append(byte)
        }
        return data
    }
}
private final class MusicArtworkRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, MusicArtworkStore.safeURL(url) else { completionHandler(nil); return }
        // Artwork requests have no cookies, credentials or application headers to forward.
        completionHandler(request)
    }
}

/// Foundation/ImageIO conversion only; no Apple application, file or network access in this helper.
enum MusicArtworkScripts {
    static let normalizeFunction = """
    function novaArtworkBase64(raw) {
        try {
            let bytes=null;
            if (raw && raw.isKindOfClass($.NSData)) bytes=raw;
            else if (raw && raw.isKindOfClass($.NSAppleEventDescriptor)) bytes=raw.data;
            if (!bytes || bytes.length<1 || bytes.length>2097152) return null;
            const source=$.CGImageSourceCreateWithData(bytes, $({kCGImageSourceShouldCache:false}));
            if (!source || Number($.CGImageSourceGetCount(source))!==1) return null;
            const properties=ObjC.castRefToObject($.CGImageSourceCopyPropertiesAtIndex(source,0,null));
            const w=Number(ObjC.unwrap(properties.objectForKey(ObjC.castRefToObject($.kCGImagePropertyPixelWidth))));
            const h=Number(ObjC.unwrap(properties.objectForKey(ObjC.castRefToObject($.kCGImagePropertyPixelHeight))));
            if (!Number.isFinite(w)||!Number.isFinite(h)||w<1||h<1||w>8192||h>8192||w*h>16000000) return null;
            const image=$.CGImageSourceCreateThumbnailAtIndex(source,0,$({
                kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:256,kCGImageSourceShouldCacheImmediately:true}));
            if (!image || $.CGImageGetWidth(image)>256 || $.CGImageGetHeight(image)>256) return null;
            const output=$.NSMutableData.data;
            const destination=$.CGImageDestinationCreateWithData(output,$('public.jpeg'),1,null);
            if (!destination) return null;
            $.CGImageDestinationAddImage(destination,image,$({kCGImageDestinationLossyCompressionQuality:0.75}));
            if (!$.CGImageDestinationFinalize(destination)||output.length<1||output.length>131072) return null;
            return ObjC.unwrap(output.base64EncodedStringWithOptions(0));
        } catch (_) { return null; }
    }
    """

    static func appleMusic(expected: MusicSnapshot) -> String {
        let expectedJSON = String(data: (try? JSONSerialization.data(withJSONObject: ["title": expected.title, "artist": expected.artist, "album": expected.album, "trackID": expected.trackIdentifier ?? ""])) ?? Data("{}".utf8), encoding: .utf8)!
        return """
        const app=Application('com.apple.Music'); if (!app.running()) throw Error('NOVA_NOT_RUNNING');
        ObjC.import('Foundation'); ObjC.import('AppKit'); ObjC.import('ScriptingBridge'); ObjC.import('ImageIO'); ObjC.import('CoreGraphics');
        \(normalizeFunction)
        const expected=\(expectedJSON);
        function matches() {
            try { const track=app.currentTrack();
                return track.name()===expected.title && track.artist()===expected.artist && track.album()===expected.album &&
                    (!expected.trackID || track.persistentID()===expected.trackID);
            } catch (_) { return false; }
        }
        let artworkBase64=null;
        if (matches()) {
            try {
                const running=$.NSRunningApplication.runningApplicationsWithBundleIdentifier('com.apple.Music');
                if (running.count>0) {
                    const music=$.SBApplication.applicationWithProcessIdentifier(running.objectAtIndex(0).processIdentifier);
                    if (!music.running) throw Error('NOVA_NOT_RUNNING');
                    music.sendMode=0x00000003|0x00000080|0x00000010; music.timeout=120;
                    // Public Music.sdef codes: current track pTrk, artworks cArt, raw data pRaw.
                    const track=music.propertyWithCode(0x7054726b);
                    const artworks=track.elementArrayWithCode(0x63417274);
                    if (artworks.count>0) artworkBase64=novaArtworkBase64(artworks.objectAtIndex(0).propertyWithCode(0x70526177).get);
                }
            } catch (_) {}
        }
        if (!matches()) artworkBase64=null;
        JSON.stringify({artworkBase64:artworkBase64});
        """
    }
}
