import Foundation
import Observation

/// Apple Notes is read-only. Scripts never fetch HTML, attachments or password-protected text.
@MainActor @Observable final class AppleNotesProvider {
    private(set) var notes: [AppleNoteReference] = []
    private(set) var snapshots: [String: AppleNoteSnapshot] = [:]
    private(set) var status: ProviderAccessState = .disconnected

    typealias Executor = @Sendable (_ source: String, _ targetBundleID: String, _ requestPermission: Bool) async throws -> Data
    @ObservationIgnored private let executor: Executor
    @ObservationIgnored private var selectedIDs: Set<String> = []
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var selectedTask: Task<Void, Never>?
    @ObservationIgnored private var listRevision: UInt64 = 0
    @ObservationIgnored private var selectedRevision: UInt64 = 0
    @ObservationIgnored private var stopped = false
    private static let target = "com.apple.Notes"

    init(bridge: AutomationBridge = AutomationBridge()) {
        executor = { source, target, request in
            guard await AutomationDictionary.supports(targetBundleID: target,
                                                       properties: ["id", "name", "plaintext", "password protected"], commands: []) else {
                throw AutomationBridgeError.unavailable
            }
            return try await bridge.execute(source: source, targetBundleID: target, requestPermission: request)
        }
    }

    /// Injection supports fixtures without accessing Notes or triggering Automation consent.
    init(executor: @escaping Executor) { self.executor = executor }

    /// The only call allowed to request consent is an explicit Connect button action.
    func connect() {
        stopped = false
        invalidateSelectedTask()
        beginList(requestPermission: true)
    }

    func refreshList() {
        stopped = false
        beginList(requestPermission: false)
    }

    func configure(ids: Set<String>) {
        guard stopped || selectedIDs != ids else { return }
        stopped = false
        selectedIDs = ids
        snapshots = snapshots.filter { ids.contains($0.key) }
        invalidateSelectedTask()
        guard !ids.isEmpty else { return }
        guard ids.count <= AppleNotesJSON.maximumSelection, ids.allSatisfy(AppleNotesJSON.validID) else {
            snapshots.removeAll(); status = .unavailable; return
        }
        startSelectedLoop()
    }

    func refresh() {
        guard !stopped else { return }
        if selectedIDs.isEmpty { refreshList() }
        else {
            invalidateSelectedTask()
            startSelectedLoop()
        }
    }

    func stop() {
        stopped = true
        listRevision &+= 1
        listTask?.cancel(); listTask = nil
        invalidateSelectedTask()
        notes.removeAll(); snapshots.removeAll(); status = .disconnected
    }

    private func invalidateSelectedTask() {
        selectedRevision &+= 1
        selectedTask?.cancel(); selectedTask = nil
    }

    private func beginList(requestPermission: Bool) {
        listRevision &+= 1
        let token = listRevision
        listTask?.cancel()
        status = .connecting
        listTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.listRevision == token, !self.stopped else { return }
            do {
                let data = try await self.executor(AppleNotesScripts.catalog, Self.target, requestPermission)
                guard !Task.isCancelled, self.listRevision == token, !self.stopped else { return }
                self.notes = try AppleNotesJSON.references(data)
                self.status = .ready
                if !self.selectedIDs.isEmpty, self.selectedTask == nil { self.startSelectedLoop() }
            } catch {
                guard !Task.isCancelled, self.listRevision == token, !self.stopped else { return }
                self.handle(error)
            }
        }
    }

    private func startSelectedLoop() {
        guard !stopped, !selectedIDs.isEmpty, selectedTask == nil,
              selectedIDs.count <= AppleNotesJSON.maximumSelection,
              selectedIDs.allSatisfy(AppleNotesJSON.validID) else { return }
        let token = selectedRevision
        let ids = selectedIDs
        selectedTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.isCurrent(token) == true else { return }
                await self?.fetchSelected(ids: ids, token: token)
                guard !Task.isCancelled, self?.isCurrent(token) == true else { return }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    private func isCurrent(_ token: UInt64) -> Bool { !stopped && selectedRevision == token }

    private func fetchSelected(ids: Set<String>, token: UInt64) async {
        if snapshots.isEmpty { status = .connecting }
        do {
            let data = try await executor(AppleNotesScripts.selected(ids: ids), Self.target, false)
            guard !Task.isCancelled, isCurrent(token) else { return }
            let parsed = try AppleNotesJSON.selected(data, expectedIDs: ids)
            snapshots = parsed.snapshots
            // Locked/deleted notes never retain an earlier plaintext or title snapshot.
            notes.removeAll { parsed.unavailableIDs.contains($0.id) }
            status = parsed.unavailableIDs.isEmpty ? .ready : .unavailable
        } catch {
            guard !Task.isCancelled, isCurrent(token) else { return }
            handle(error)
        }
    }

    private func handle(_ error: any Error) {
        if error is CancellationError || (error as? AutomationBridgeError) == .cancelled { return }
        notes.removeAll(); snapshots.removeAll()
        if let error = error as? AutomationBridgeError {
            switch error {
            case .notRunning: status = .notRunning
            case .permissionRequired: status = .permissionRequired
            case .denied: status = .denied
            case .unavailable, .targetNotAllowed: status = .unavailable
            case .cancelled: return
            default: status = .failed
            }
        } else { status = .failed }
    }
}

enum AppleNotesJSON {
    static let maximumSelection = 50
    static let maximumOutput = 256 * 1024
    enum ParseError: Error { case invalid, tooLarge }
    private struct Reference: Decodable { let id: String; let title: String }
    private struct Selected: Decodable {
        let id: String
        let available: Bool
        let title: String?
        let text: String?
    }
    struct SelectionResult {
        let snapshots: [String: AppleNoteSnapshot]
        let unavailableIDs: Set<String>
    }
    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf16.count <= 256 && !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    static func references(_ data: Data) throws -> [AppleNoteReference] {
        guard data.count <= maximumOutput else { throw ParseError.tooLarge }
        let decoded = try JSONDecoder().decode([Reference].self, from: data)
        guard decoded.count <= 500, Set(decoded.map(\.id)).count == decoded.count,
              decoded.allSatisfy({ validID($0.id) && $0.title.utf16.count <= 120 }) else { throw ParseError.invalid }
        return decoded.map { AppleNoteReference(id: $0.id, title: $0.title) }
    }
    static func selected(_ data: Data, expectedIDs: Set<String>) throws -> SelectionResult {
        guard data.count <= maximumOutput else { throw ParseError.tooLarge }
        let decoded = try JSONDecoder().decode([Selected].self, from: data)
        guard decoded.count <= maximumSelection, Set(decoded.map(\.id)) == expectedIDs,
              Set(decoded.map(\.id)).count == decoded.count else { throw ParseError.invalid }
        var snapshots: [String: AppleNoteSnapshot] = [:]
        var unavailable = Set<String>()
        for item in decoded {
            guard validID(item.id) else { throw ParseError.invalid }
            if !item.available {
                guard item.title == nil, item.text == nil else { throw ParseError.invalid }
                unavailable.insert(item.id); continue
            }
            guard let title = item.title, let text = item.text, title.utf16.count <= 120, text.utf16.count <= 512 else { throw ParseError.invalid }
            snapshots[item.id] = AppleNoteSnapshot(id: item.id, title: title, text: text)
        }
        return SelectionResult(snapshots: snapshots, unavailableIDs: unavailable)
    }
}

enum AppleNotesScripts {
    // Collection length and indexed/byId specifiers use the public JXA object-specifier API.
    static let catalog = """
    const app=Application('com.apple.Notes'); if (!app.running()) throw Error('NOVA_NOT_RUNNING');
    function clipped(value,limit) {
      if (typeof value!=='string') throw Error('NOVA_UNAVAILABLE');
      let result=value.slice(0,limit);
      const tail=result.charCodeAt(result.length-1);
      if (tail>=0xD800 && tail<=0xDBFF) result=result.slice(0,-1);
      return result;
    }
    const count=app.notes.length;
    if (!Number.isInteger(count) || count<0) throw Error('NOVA_UNAVAILABLE');
    const result=[];
    for (let i=0; i<Math.min(count,500); i++) {
      const note=app.notes.at(i);
      if (note.passwordProtected()) continue;
      const id=note.id();
      if (typeof id!=='string' || id.length===0 || id.length>256) throw Error('NOVA_UNAVAILABLE');
      result.push({id:id,title:clipped(note.name(),120)});
    }
    JSON.stringify(result);
    """
    static func selected(ids: Set<String>) -> String {
        // JSON literals are generated by the encoder; a note ID can never become script source.
        let encoded = try! JSONEncoder().encode(ids.sorted())
        let literal = String(decoding: encoded, as: UTF8.self)
        return """
        const app=Application('com.apple.Notes'); if (!app.running()) throw Error('NOVA_NOT_RUNNING');
        function clipped(value,limit) {
          if (typeof value!=='string') throw Error('NOVA_UNAVAILABLE');
          let result=value.slice(0,limit);
          const tail=result.charCodeAt(result.length-1);
          if (tail>=0xD800 && tail<=0xDBFF) result=result.slice(0,-1);
          return result;
        }
        const ids=\(literal);
        const result=[];
        for (const id of ids) {
          const note=app.notes.byId(id);
          if (!note.exists() || note.passwordProtected()) { result.push({id:id,available:false}); continue; }
          result.push({id:id,available:true,title:clipped(note.name(),120),text:clipped(note.plaintext(),512)});
        }
        JSON.stringify(result);
        """
    }
}
