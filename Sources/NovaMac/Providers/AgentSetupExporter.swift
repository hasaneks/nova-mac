import Foundation

/// Exports reviewable fragments. Never reads or changes Codex/Claude/Cursor/Antigravity settings.
enum AgentSetupExporter {
    @discardableResult static func export(to parent: URL, bundle: Bundle = .main) throws -> URL {
        let folder = parent.appendingPathComponent("NovaAgentSetup-" + String(UUID().uuidString.prefix(8)), isDirectory: true)
        guard let observer = bundle.url(forResource: "nova_agent_hook", withExtension: "py") else { throw DocumentError.invalid }
        var fragments: [(String, Data)] = []
        let destination = folder.appendingPathComponent("nova_agent_hook.py")
        let commandPrefix = "python3 -I " + shellQuote(destination.path)
        for name in ["codex-hooks.fragment", "claude-hooks.fragment", "claude-statusline.fragment", "cursor-hooks.fragment", "antigravity-hooks.fragment"] {
            guard let url = bundle.url(forResource: name, withExtension: "json"),
                  let source = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else { throw DocumentError.invalid }
            let updated = replaceCommands(source, commandPrefix: commandPrefix)
            fragments.append((name + ".json", try JSONSerialization.data(withJSONObject: updated, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])))
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try FileManager.default.copyItem(at: observer, to: destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path)
            for (name, data) in fragments {
                let url = folder.appendingPathComponent(name)
                try data.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
            let guide = """
            Nova — AI bağlantısı / AI connection

            Türkçe
            • Python 3 ve bağlanacak Codex/Claude/Cursor/Antigravity sürümü gereklidir.
            • Bu klasörü sabit bir yerde tutun; JSON içindeki komutlar tam dosya yolunu kullanır.
            • Fragmentleri mevcut hook ayarlarıyla birleştirin. Mevcut ayar dosyanızı tümüyle değiştirmeyin.
            • Codex: codex-hooks.fragment.json içeriğini belgelenmiş hooks.json yapılandırmasıyla birleştirin.
            • Claude: claude-hooks.fragment.json içeriğini settings.json ile birleştirin.
            • Cursor: cursor-hooks.fragment.json içeriğini ~/.cursor/hooks.json ile birleştirin.
            • Antigravity: antigravity-hooks.fragment.json içindeki "nova-agent-observer" girdisini ~/.gemini/config/hooks.json dosyasına ekleyin.
            • Cursor ve Antigravity için kota gösterilmez; yalnız etkinlik görünür.
            • Claude kullanım oranları için statusline fragmenti isteğe bağlıdır. Kendi statusline'ınız varsa onu değiştirmeyin; Nova komutunu kendiniz zincirleyin.
            • Nova'da AI bağlantısını açın ve yeni bir ajan oturumunda doğrulayın. Kaldırmak için eklenen komutları ayarlardan silin.
            • Codex yanıt bitişini Stop hook'u, plan limitlerini `codex app-server` ile bildirir. Eski veri “Bilinmiyor” olarak gösterilir.
            • Hook yalnız oturum özeti yazar: oturum başlığı (ilk istemin ilk satırı, en çok 60 karakter), araç türü, dosya adı (yol değil) ve komutun ilk kelimesi. İzin kararı vermez; istemin tamamını, içerik, transcript veya anahtar kaydetmez.

            English
            • Requires Python 3 and a Codex/Claude/Cursor/Antigravity version supporting the documented hooks.
            • Keep this folder at a stable location; commands use its absolute path.
            • Merge fragments into existing hook settings. Do not replace your entire settings file.
            • Codex: merge codex-hooks.fragment.json into the documented hooks.json configuration.
            • Claude: merge claude-hooks.fragment.json into settings.json.
            • Cursor: merge cursor-hooks.fragment.json into ~/.cursor/hooks.json.
            • Antigravity: add the "nova-agent-observer" entry of antigravity-hooks.fragment.json to ~/.gemini/config/hooks.json.
            • Cursor and Antigravity show activity only; no quota is shown.
            • The Claude statusline fragment is optional for usage data. If you already have a statusline, keep it and chain Nova's command yourself.
            • Enable AI in Nova and verify in a new agent session. Remove the added commands to uninstall.
            • Codex reports turn completion through its Stop hook and plan limits through `codex app-server`. Stale data displays as “Unknown”.
            • The observer writes session summaries only: a session title (first line of the first prompt, up to 60 characters), tool kind, file name (not path) and the command's first word. It does not decide approvals or store full prompts, content, transcripts or keys.

            Codex: https://learn.chatgpt.com/docs/hooks
            Claude: https://code.claude.com/docs/en/hooks
            Claude statusline: https://code.claude.com/docs/en/statusline
            Cursor: https://cursor.com/docs/agent/hooks
            Antigravity: https://antigravity.google/docs/hooks
            """
            try Data(guide.utf8).write(to: folder.appendingPathComponent("README.txt"), options: .atomic)
        } catch {
            // This fresh, UUID-named directory is wholly owned by this operation.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return folder
    }
    private static func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
    private static func replaceCommands(_ value: Any, commandPrefix: String) -> Any {
        if let dictionary = value as? [String: Any] {
            return dictionary.mapValues { item -> Any in
                if let command = item as? String, command.hasPrefix("python3 -I \"/ABSOLUTE/PATH/nova_agent_hook.py\"") {
                    return command.replacingOccurrences(of: "python3 -I \"/ABSOLUTE/PATH/nova_agent_hook.py\"", with: commandPrefix)
                }
                return replaceCommands(item, commandPrefix: commandPrefix)
            }
        }
        if let array = value as? [Any] { return array.map { replaceCommands($0, commandPrefix: commandPrefix) } }
        return value
    }
}
