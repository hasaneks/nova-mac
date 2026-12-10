#if DEBUG
import AppKit
import SwiftUI

/// Gallery stills for the launcher: empty, a mixed query, a calculation and a conversion. Apps are real
/// bundles on this Mac; file rows are fixtures that exist only in the render.
@MainActor enum LauncherGallery {
    static func render(store: AppStore, into folder: URL) {
        let band = CGSize(width: 190, height: 32)
        let apps = ["/System/Applications/Calendar.app", "/System/Applications/Calculator.app", "/Applications/Safari.app",
                    "/System/Applications/Utilities/Terminal.app", "/System/Applications/TextEdit.app"]
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { LauncherAppIndex.app(at: URL(fileURLWithPath: $0)) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let files = ["Documents/Takvim Planı.pdf", "Desktop/Tatil fotoğrafları", "Documents/Kira tablosu.numbers"]
            .map { home.appendingPathComponent($0) }
        for (name, query) in [("empty", ""), ("query", "ta"), ("calculator", "12,5*4 + 2^3"), ("unit", "5 km to mi"),
                              ("action", "bekle")] {
            let model = LauncherModel(store: store)
            model.appIndex.galleryFixture(apps)
            model.galleryFixture(query: query, files: files)
            if name == "query" { model.selection = 1 }
            let board = LauncherGalleryBoard(model: model, band: band)
            let renderer = ImageRenderer(content: board)
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: folder.appendingPathComponent("launcher-\(name).png"))
            }
        }
    }
}

/// A wallpaper strip with the launcher at the top center; the dashed outline marks the camera band.
private struct LauncherGalleryBoard: View {
    let model: LauncherModel
    let band: CGSize
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.36, green: 0.5, blue: 0.66), Color(red: 0.79, green: 0.72, blue: 0.65)],
                           startPoint: .top, endPoint: .bottom)
            LauncherView(model: model, band: band.height, width: LauncherController.width, previewOnly: true)
                .frame(height: band.height + model.bodyHeight, alignment: .top)
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(.red.opacity(0.7))
                .frame(width: band.width, height: band.height)
        }
        .frame(width: 820, height: band.height + model.bodyHeight + 60, alignment: .top)
    }
}
#endif
