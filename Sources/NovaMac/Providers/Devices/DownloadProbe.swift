#if DEBUG
import AppKit
import Foundation

/// Debug-only check of `DownloadMonitor` across processes, the way a browser publishes:
/// `Nova --download-probe <folder>` subscribes to a new folder inside `<folder>`, then starts two child copies of Nova
/// (`--download-publish <file> finish|cancel`) that each publish a file `Progress` and either finish the file or
/// give up half way. Passes when the finished file is reported once with its final name and the cancelled one is not.
@MainActor enum DownloadProbe {
    static var requested: Bool {
        CommandLine.arguments.contains("--download-probe") || CommandLine.arguments.contains("--download-publish")
    }

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--download-publish"), flag + 2 < arguments.count {
            publish(URL(fileURLWithPath: arguments[flag + 1]), finish: arguments[flag + 2] == "finish")
            return
        }
        guard let flag = arguments.firstIndex(of: "--download-probe"), flag + 1 < arguments.count else { exit(2) }
        let parent = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
        Task { @MainActor in
            let failures = await check(parent)
            print(failures == 0 ? "DOWNLOAD OK" : "DOWNLOAD FAILED \(failures)")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// Child: behaves like a browser writing "<name>.download" and renaming it when done.
    private static func publish(_ final: URL, finish: Bool) {
        let partial = final.appendingPathExtension("download")
        FileManager.default.createFile(atPath: partial.path, contents: Data())
        let progress = Progress(totalUnitCount: 100)
        progress.kind = .file
        progress.fileOperationKind = .downloading
        progress.fileURL = partial
        progress.publish()
        Task { @MainActor in
            let steps = finish ? 10 : 4
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(200))
                progress.completedUnitCount = Int64(step * 10)
            }
            if finish {
                try? Data("nova".utf8).write(to: partial)
                try? FileManager.default.moveItem(at: partial, to: final)
            } else {
                try? FileManager.default.removeItem(at: partial)
            }
            progress.unpublish()
            try? await Task.sleep(for: .milliseconds(300))
            exit(0)
        }
    }

    private static func check(_ parent: URL) async -> Int {
        let folder = parent.appendingPathComponent("NovaDownloadProbe-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var failures = 0
        func expect(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail)
            if !ok { failures += 1 }
        }
        let monitor = DownloadMonitor.shared
        var finished: [URL] = []
        monitor.onFinish = { finished.append($0) }
        monitor.start(folder: folder)
        expect("subscribed", monitor.isRunning && monitor.access == .allowed)

        func child(_ name: String, _ mode: String) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = ["--download-publish", folder.appendingPathComponent(name).path, mode]
            try process.run()
            return process
        }

        // Finished download: seen by its final name, progress rises, reported once.
        var seenName: String?
        var highest = 0.0
        do {
            let process = try child("Report.pdf", "finish")
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline, finished.isEmpty {
                if let item = monitor.state.latest {
                    seenName = item.name
                    highest = max(highest, item.fraction ?? 0)
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            process.waitUntilExit()
        } catch {
            expect("child started", false, String(describing: error))
        }
        expect("seen while running", seenName == "Report.pdf", seenName ?? "nil")
        expect("progress observed", highest >= 0.5, String(format: "%.2f", highest))
        expect("finished reported", finished.map(\.lastPathComponent) == ["Report.pdf"], finished.map(\.lastPathComponent).description)
        expect("state cleared", !monitor.state.isActive)

        // Cancelled half way: shown while running, never reported.
        var seenCancel = false
        do {
            let process = try child("Big.dmg", "cancel")
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                if monitor.state.latest?.name == "Big.dmg" { seenCancel = true }
                if seenCancel, !monitor.state.isActive, !process.isRunning { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? await Task.sleep(for: .seconds(4))
        } catch {
            expect("child started", false, String(describing: error))
        }
        expect("cancelled seen", seenCancel)
        expect("cancelled not reported", finished.count == 1, finished.map(\.lastPathComponent).description)
        expect("cancelled cleared", !monitor.state.isActive)

        monitor.stop()
        expect("stopped", !monitor.isRunning)
        try? FileManager.default.removeItem(at: folder)
        return failures
    }
}
#endif
