import ImageIO
import SwiftUI

extension TransformAction {
    /// The choice's own label inside its tile: "JPEG'e çevir", "Yarı boyut", "720p".
    @MainActor var title: String {
        switch self {
        case .convert(let format): L("transform.to.\(format.rawValue)")
        case .convertVideo(let container): L("transform.to.\(container.rawValue)")
        case .resize(.half): L("transform.half")
        case .resize(.max1920): "1920 px"
        case .resize(.max1280): "1280 px"
        case .removeBackground: L("transform.intent.background")
        case .compressVideo(.p1080): "1080p"
        case .compressVideo(.p720): "720p"
        case .trimVideo(let seconds): String(format: L("transform.trimFirst"), seconds)
        case .gif: "GIF"
        case .mergePDF: L("transform.intent.merge")
        case .compressPDF: "PDF"
        case .extract: L("transform.intent.extract")
        case .zip: "Zip"
        }
    }

    /// The label when the files cannot simply be rewrapped ("MP4'e çevir (yeniden kodla)").
    @MainActor func title(reencode: Bool) -> String {
        if reencode, case .convertVideo(let container) = self { return L("transform.to.\(container.rawValue).reencode") }
        return title
    }

    /// The run's heading: the tile and, when the tile has several choices, the one picked ("Küçült · 1280 px").
    @MainActor var runTitle: String { runTitle(reencode: false) }

    @MainActor func runTitle(reencode: Bool) -> String {
        let intent = TransformIntent.of(self)
        switch intent {
        case .format: return title(reencode: reencode)
        case .shrink, .compress, .trim: return intent.title + " · " + title
        default: return intent.title
        }
    }

    /// The target format's short name for the Format tile ("HEIC · PNG").
    var formatName: String? {
        switch self {
        case .convert(let format): format == .webp ? "WebP" : format.rawValue.uppercased()
        case .convertVideo(let container): container.rawValue.uppercased()
        default: nil
        }
    }

    var symbol: String {
        switch self {
        case .convert: "photo"
        case .convertVideo, .compressVideo: "film"
        case .resize: "arrow.down.right.and.arrow.up.left"
        case .removeBackground: "person.and.background.dotted"
        case .trimVideo: "timeline.selection"
        case .gif: "photo.stack"
        case .mergePDF: "doc.on.doc"
        case .compressPDF: "doc.richtext"
        case .extract: "arrow.up.bin"
        case .zip: "doc.zipper"
        }
    }
}

extension TransformIntent {
    @MainActor var title: String {
        switch self {
        case .format: L("transform.intent.format")
        case .shrink: L("transform.intent.shrink")
        case .background: L("transform.intent.background")
        case .compress: L("transform.compress")
        case .trim: L("transform.trim")
        case .gif: "GIF"
        case .merge: L("transform.intent.merge")
        case .extract: L("transform.intent.extract")
        case .zip: "Zip"
        }
    }

    var symbol: String {
        switch self {
        case .format: "arrow.triangle.2.circlepath"
        case .shrink: "arrow.down.right.and.arrow.up.left"
        case .background: "person.and.background.dotted"
        case .compress: "rectangle.compress.vertical"
        case .trim: "timeline.selection"
        case .gif: "photo.stack"
        case .merge: "doc.on.doc"
        case .extract: "arrow.up.bin"
        case .zip: "doc.zipper"
        }
    }
}

extension TransformError {
    @MainActor var title: String {
        switch self {
        case .unreadable: L("transform.error.unreadable")
        case .unsupported: L("transform.error.unsupported")
        case .locked: L("transform.error.locked")
        case .encrypted: L("transform.error.encrypted")
        case .tooLarge: L("transform.error.tooLarge")
        case .noSubject: L("transform.error.noSubject")
        case .alreadySmall, .notSmaller: L("transform.error.alreadySmall")
        case .alreadyShort: L("transform.error.alreadyShort")
        case .cannotSave: L("transform.error.cannotSave")
        case .failed: L("transform.error.failed")
        }
    }
}

extension ShelfTransformer {
    /// What every Convert chip does: the action on the selection, or on every shelf file when nothing is selected.
    @discardableResult func runOnShelf(_ action: TransformAction, store: ShelfStore = .shared) -> Int {
        run(action, on: store.transformTargets, archiveName: L("transform.archive"))
    }
}

/// Header control: slides the Convert surface in over the tiles, and back out.
struct ShelfTransformButton: View {
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var shelf: ShelfStore { ShelfStore.shared }

    var body: some View {
        let open = shelf.actionsOpen
        let selected = shelf.items.filter { shelf.selection.contains($0.id) }.count
        Button {
            guard !controls.previewOnly else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : NovaMotion.content) {
                if open { shelf.actionsOpen = false } else { shelf.openActions() }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: open ? "xmark" : "wand.and.sparkles").font(.system(size: 11, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 13)
                Text(L("transform.menu")).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                if selected > 0 {
                    Text(selected.formatted(.number.locale(Localization.shared.locale)))
                        .font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .contentTransition(.numericText(value: Double(selected)))
                        .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                        .background(Color.white.opacity(0.25), in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10).frame(height: 26)
            .background(open || selected > 0 ? Color.accentColor.opacity(open ? 1 : 0.85) : Color.white.opacity(0.1), in: Capsule())
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : NovaMotion.snappy, value: selected)
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .fixedSize()
        .focusable(controls.keyboardActive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("transform.menu"))
        .accessibilityValue(selected > 0 ? selected.formatted() : "")
        .accessibilityAddTraits(open ? .isSelected : [])
        .help(L("transform.menu"))
    }
}

/// What the Convert surface knows about a selected file without decoding it: size on disk and pixel size.
struct ShelfFileFacts: Equatable {
    var bytes: Int64?
    var pixels: (width: Int, height: Int)?

    static func == (lhs: ShelfFileFacts, rhs: ShelfFileFacts) -> Bool {
        lhs.bytes == rhs.bytes && lhs.pixels?.width == rhs.pixels?.width && lhs.pixels?.height == rhs.pixels?.height
    }

    /// File size and, for images, the header's pixel size (ImageIO reads properties without decoding).
    @MainActor static func read(_ item: ShelfItem, kind: TransformFileKind) -> ShelfFileFacts {
        let values = try? item.url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        var facts = ShelfFileFacts(bytes: values?.isDirectory == true ? nil : values?.fileSize.map(Int64.init))
        if kind == .image, let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int {
            facts.pixels = (width, height)
        }
        return facts
    }
}

/// The Convert surface in place of the tiles. Left: the selected files. Right, one step at a time:
/// intent tiles → the tile's choices → quality for lossy formats → progress → the result with Show.
struct ShelfActionSurface: View {
    let namespace: Namespace.ID
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var refused: TransformAction?
    private var shelf: ShelfStore { ShelfStore.shared }
    private var transformer: ShelfTransformer { ShelfTransformer.shared }

    var body: some View {
        let targets = shelf.transformTargets
        let groups = TransformIntent.groups(for: transformer.actions(for: targets))
        let facts = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, transformer.facts(of: $0)) })
        let step = shelf.convertStep
        let live: TransformRunSummary? = if case .run(let run) = step, run.outcome == nil { transformer.summary(of: run) } else { nil }
        HStack(alignment: .center, spacing: 12) {
            ShelfTargetSummary(items: targets, facts: facts, namespace: namespace, isPrivate: isPrivate)
                .frame(width: 88)
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1).padding(.vertical, 8)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                content(step, groups: groups, targets: targets, facts: facts, live: live)
                    .id(Self.key(step, groups: groups))
                    .transition(reduceMotion ? .opacity : .push(from: Self.depth(step) > 0 ? .trailing : .leading))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .clipped()
        }
        .onAppear { shown = true }
        .onChange(of: live, initial: true) { settle() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("transform.menu"))
    }

    // MARK: Steps

    @ViewBuilder
    private func content(_ step: ShelfConvertStep, groups: [(intent: TransformIntent, actions: [TransformAction])],
                         targets: [ShelfItem], facts: [UUID: ShelfFileFacts], live: TransformRunSummary?) -> some View {
        switch step {
        case .options(let intent):
            if let group = groups.first(where: { $0.intent == intent }) {
                options(intent, group.actions, targets: targets, facts: facts)
            } else {
                tiles(groups)
            }
        case .confirm(let action):
            confirm(action, back: (groups.first { $0.intent == .format }?.actions.count ?? 0) > 1 ? .options(.format) : .pick)
        case .run(let run):
            ShelfConvertRunView(run: run, live: live, isPrivate: isPrivate) { go(.pick) }
        case .pick:
            tiles(groups)
        }
    }

    /// Step 1: one large tile per intent.
    private func tiles(_ groups: [(intent: TransformIntent, actions: [TransformAction])]) -> some View {
        NotchScroll(axis: .horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(groups.enumerated()), id: \.element.intent) { index, group in
                    intentTile(group.intent, group.actions)
                        .modifier(TileEntrance(shown: shown || controls.stillFrame || reduceMotion, index: index))
                }
            }
            .padding(.vertical, 2)
            .frame(maxHeight: .infinity)
        }
    }

    private func intentTile(_ intent: TransformIntent, _ actions: [TransformAction]) -> some View {
        let names = actions.compactMap(\.formatName)
        let subtitle = intent == .format && names.count <= 2 ? names.joined(separator: " · ") : nil
        let single = actions.count == 1 ? actions.first : nil
        let denied = single != nil && refused == single
        return Button { choose(intent, actions) } label: {
            VStack(spacing: 6) {
                Image(systemName: intent.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.12), in: Circle())
                Text(intent.title)
                    .font(.system(size: 11, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle).font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(width: 66, height: 100)
            .background(Color.white.opacity(denied ? 0.03 : 0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if actions.count > 1 {
                    Image(systemName: "chevron.right").font(.system(size: 7, weight: .heavy))
                        .foregroundStyle(Color.white.opacity(0.35)).padding(7)
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if denied { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.orange.opacity(0.8), lineWidth: 1) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .offset(x: denied && !reduceMotion ? 2 : 0)
        }
        .buttonStyle(NotchControlStyle(shape: .rounded))
        .focusable(controls.keyboardActive)
        .accessibilityLabel(intent.title)
        .accessibilityValue(subtitle ?? "")
        .help(intent.title)
    }

    /// Step 2: the tile's choices, each with its result where it is known ("960 × 640").
    private func options(_ intent: TransformIntent, _ actions: [TransformAction], targets: [ShelfItem],
                         facts: [UUID: ShelfFileFacts]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            stepHeader(intent.title, back: .pick)
            // A mixed selection gets one compact row per file kind (images, then video, then PDF).
            let rows = Self.kindRows(actions)
            NotchScroll(axis: .horizontal) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                        HStack(spacing: 6) {
                            ForEach(Array(row.enumerated()), id: \.element) { index, action in
                                optionTile(action, hint: hint(action, targets: targets, facts: facts), compact: rows.count > 1)
                                    .modifier(TileEntrance(shown: shown || controls.stillFrame || reduceMotion,
                                                           index: rowIndex * 3 + index))
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 2)
    }

    private struct Hint { var text: String; var blocks: Bool }

    private static func kindRows(_ actions: [TransformAction]) -> [[TransformAction]] {
        let kinds: [TransformFileKind] = [.image, .video, .pdf]
        let rows = kinds.map { kind in actions.filter { $0.accepts(kind) && !kinds.prefix { $0 != kind }.contains(where: $0.accepts) } }
        let rest = actions.filter { action in !kinds.contains(where: action.accepts) }
        return (rows + [rest]).filter { !$0.isEmpty }
    }

    private func hint(_ action: TransformAction, targets: [ShelfItem], facts: [UUID: ShelfFileFacts]) -> Hint? {
        guard case .resize(let resize) = action else { return nil }
        let sizes = targets.filter { transformer.kind(of: $0) == .image }.map { facts[$0.id]?.pixels }
        guard !sizes.isEmpty, sizes.allSatisfy({ $0 != nil }) else { return nil }
        let known = sizes.compactMap { $0 }
        if known.allSatisfy({ resize.maxPixel(width: $0.width, height: $0.height) == nil }) {
            return Hint(text: L("transform.error.alreadySmall"), blocks: true)
        }
        guard known.count == 1, let only = known.first else { return nil }
        let size = resize.size(width: only.width, height: only.height)
        let locale = Localization.shared.locale
        return Hint(text: "\(size.width.formatted(.number.grouping(.never).locale(locale))) × "
                        + size.height.formatted(.number.grouping(.never).locale(locale)), blocks: false)
    }

    private func optionTile(_ action: TransformAction, hint: Hint?, compact: Bool) -> some View {
        let denied = refused == action
        let blocked = hint?.blocks == true
        return Button { pick(action) } label: {
            HStack(spacing: compact ? 7 : 9) {
                Image(systemName: action.symbol)
                    .font(.system(size: compact ? 11 : 13, weight: .semibold))
                    .frame(width: compact ? 24 : 30, height: compact ? 24 : 30)
                    .background(Color.white.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title(reencode: reencodes(action))).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if let hint {
                        Text(hint.text).font(.system(size: 10, weight: .medium)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                    }
                }
            }
            .foregroundStyle(.white.opacity(blocked ? 0.45 : 1))
            .padding(.leading, compact ? 6 : 8).padding(.trailing, compact ? 12 : 14)
            .frame(height: compact ? 36 : 58)
            .background(Color.white.opacity(denied ? 0.03 : 0.08), in: RoundedRectangle(cornerRadius: compact ? 11 : 14, style: .continuous))
            .overlay {
                if denied {
                    RoundedRectangle(cornerRadius: compact ? 11 : 14, style: .continuous).strokeBorder(Color.orange.opacity(0.8), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: compact ? 11 : 14, style: .continuous))
            .fixedSize()
            .offset(x: denied && !reduceMotion ? 2 : 0)
        }
        .buttonStyle(NotchControlStyle(shape: .rounded))
        .disabled(blocked)
        .focusable(controls.keyboardActive)
        .accessibilityLabel(action.runTitle(reencode: reencodes(action)))
        .accessibilityValue(hint?.text ?? "")
        .help(action.runTitle(reencode: reencodes(action)))
    }

    /// Step 3, lossy formats only: quality, then start.
    private func confirm(_ action: TransformAction, back: ShelfConvertStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            stepHeader(TransformIntent.format.title, back: back)
            HStack(alignment: .bottom, spacing: 12) {
                ShelfQualityControl()
                Spacer(minLength: 0)
                Button { start(action) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "wand.and.sparkles").font(.system(size: 12, weight: .bold))
                        Text(action.title(reencode: reencodes(action))).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 36)
                    .background(Color.accentColor.opacity(refused == action ? 0.5 : 1), in: Capsule())
                    .contentShape(Capsule())
                    .fixedSize()
                }
                .buttonStyle(NotchControlStyle(shape: .capsule))
                .focusable(controls.keyboardActive)
                .help(action.title(reencode: reencodes(action)))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 2)
    }

    private func stepHeader(_ title: String, back: ShelfConvertStep) -> some View {
        Button { go(back) } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.leading, 8).padding(.trailing, 11).frame(height: 24)
            .background(Color.white.opacity(0.1), in: Capsule())
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .focusable(controls.keyboardActive)
        .accessibilityLabel(L("transform.back"))
        .accessibilityValue(title)
    }

    // MARK: Flow

    private func reencodes(_ action: TransformAction) -> Bool {
        transformer.reencodes(action, items: shelf.transformTargets)
    }

    private func choose(_ intent: TransformIntent, _ actions: [TransformAction]) {
        if actions.count == 1, let action = actions.first { pick(action) } else { go(.options(intent)) }
    }

    private func pick(_ action: TransformAction) {
        if action.asksQuality { go(.confirm(action)) } else { start(action) }
    }

    private func start(_ action: TransformAction) {
        guard !controls.previewOnly else { return }
        let idle = shelf.transformTargets.filter { item in
            guard action.accepts(transformer.source(of: item)) else { return false }
            if case .running? = transformer.phases[item.id] { return false }
            return true
        }
        guard transformer.runOnShelf(action) > 0 else {
            // Every target is busy or none takes this action: a short nudge, nothing starts.
            withAnimation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.3)) { refused = action }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.snappy(duration: 0.2)) { if refused == action { refused = nil } }
            }
            return
        }
        let ids = idle.map(\.id)
        go(.run(ShelfConvertRun(action: action, items: ids, started: Date())))
    }

    private func go(_ step: ShelfConvertStep) {
        guard !controls.previewOnly else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : NovaMotion.content) { shelf.convertStep = step }
    }

    /// Freezes the run's outcome once every file has finished; a fully cancelled run returns to the tiles.
    private func settle() {
        guard case .run(let run) = shelf.convertStep, run.outcome == nil,
              let outcome = transformer.outcome(of: run, items: shelf.items) else { return }
        if outcome.outputs.isEmpty && outcome.failures.isEmpty {
            go(.pick)
            return
        }
        var finished = run
        finished.outcome = outcome
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : NovaMotion.content) { shelf.convertStep = .run(finished) }
    }

    private static func depth(_ step: ShelfConvertStep) -> Int {
        switch step {
        case .pick: 0
        case .options: 1
        case .confirm: 2
        case .run: 3
        }
    }

    /// Identity of what the right side shows; changing it plays the step transition.
    private static func key(_ step: ShelfConvertStep, groups: [(intent: TransformIntent, actions: [TransformAction])]) -> String {
        switch step {
        case .pick: "pick"
        case .options(let intent): groups.contains { $0.intent == intent } ? "options.\(intent.rawValue)" : "pick"
        case .confirm: "confirm"
        case .run(let run): run.outcome == nil ? "run" : "result"
        }
    }
}

/// Progress, then the result: a check (or the error), sizes before and after, Show in Finder, and that it is on the shelf.
private struct ShelfConvertRunView: View {
    let run: ShelfConvertRun
    let live: TransformRunSummary?
    let isPrivate: Bool
    let onBack: () -> Void
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var shelf: ShelfStore { ShelfStore.shared }
    private var transformer: ShelfTransformer { ShelfTransformer.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: run.action.symbol).font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.6)).accessibilityHidden(true)
                Text(run.action.runTitle(reencode: transformer.reencodes(run.action, items: shelf.items.filter { run.items.contains($0.id) }))).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let live, live.total > 1 {
                    Text("\(live.finished.formatted())/\(live.total.formatted())")
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Color.white.opacity(0.6))
                }
            }
            .frame(height: 24)
            if let outcome = run.outcome {
                result(outcome)
            } else {
                progress(live)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 2)
    }

    private func progress(_ live: TransformRunSummary?) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                if let fraction = live?.fraction {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule().fill(Color.accentColor).frame(width: max(8, proxy.size.width * fraction))
                                .animation(reduceMotion ? nil : .linear(duration: 0.25), value: fraction)
                        }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)
                    HStack {
                        Text(L("transform.running")).foregroundStyle(Color.white.opacity(0.6))
                        Spacer()
                        Text(fraction.formatted(.percent.precision(.fractionLength(0)).locale(Localization.shared.locale)))
                            .monospacedDigit().foregroundStyle(.white)
                    }
                    .font(.system(size: 11, weight: .semibold))
                } else {
                    HStack(spacing: 8) {
                        ShelfSpinner().frame(width: 16, height: 16)
                        Text(L("transform.running")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.7))
                    }
                    .frame(height: 30)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("transform.running"))
            .accessibilityValue(live?.fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")
            NotchIconButton(symbol: "xmark", label: L("action.cancel"), size: 30, iconSize: 11) {
                guard !controls.previewOnly else { return }
                for item in shelf.items where run.items.contains(item.id) { transformer.cancel(item) }
            }
        }
    }

    @ViewBuilder private func result(_ outcome: ShelfConvertRun.Outcome) -> some View {
        let ok = !outcome.outputs.isEmpty
        let locale = Localization.shared.locale
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, ok ? Color.green : Color.orange)
                    .symbolEffect(.bounce, options: .nonRepeating, value: ok)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(ok ? L("transform.done") : (outcome.failures.first?.title ?? L("transform.error.failed")))
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        if ok, !outcome.failures.isEmpty {
                            Text("\(outcome.failures.count.formatted()) × \(outcome.failures[0].title)")
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.orange).lineLimit(1)
                        }
                    }
                    if ok, let detail = detail(outcome, locale: locale) {
                        Text(detail).font(.system(size: 11, weight: .medium)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.65)).lineLimit(1).truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                if ok {
                    Button {
                        guard !controls.previewOnly else { return }
                        NSWorkspace.shared.activateFileViewerSelecting(outcome.outputs)
                    } label: {
                        Label(L("transform.reveal"), systemImage: "magnifyingglass")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            .padding(.horizontal, 11).frame(height: 26)
                            .background(Color.accentColor, in: Capsule())
                            .contentShape(Capsule())
                            .fixedSize()
                    }
                    .buttonStyle(NotchControlStyle(shape: .capsule))
                    .focusable(controls.keyboardActive)
                    .help(L("shelf.reveal"))
                    Label(L("transform.onShelf"), systemImage: "tray.and.arrow.down.fill")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.green).lineLimit(1)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Color.green.opacity(0.14), in: Capsule())
                        .fixedSize()
                }
                Spacer(minLength: 0)
                NotchIconButton(symbol: "arrow.uturn.backward", label: L("transform.back"), size: 26, iconSize: 11) { onBack() }
            }
        }
    }

    /// "1,2 MB → 420 KB · %65 daha küçük", the save folder when it moved, else the output's name.
    private func detail(_ outcome: ShelfConvertRun.Outcome, locale: Locale) -> String? {
        if let folder = outcome.relocatedTo {
            return String(format: L("transform.savedIn"), FileManager.default.displayName(atPath: folder.path))
        }
        if outcome.sourceBytes > 0, outcome.outputBytes > 0 {
            let style = ByteCountFormatStyle(style: .file, locale: locale)
            var text = outcome.sourceBytes.formatted(style) + " → " + outcome.outputBytes.formatted(style)
            if let saved = TransformSizeChange.savedPercent(from: outcome.sourceBytes, to: outcome.outputBytes) {
                text += " · " + String(format: L("transform.smaller"), saved)
            }
            return text
        }
        if outcome.outputs.count == 1, let output = outcome.outputs.first {
            return isPrivate ? output.pathExtension.uppercased() : output.lastPathComponent
        }
        return String(format: L("transform.files"), outcome.outputs.count)
    }
}

/// The files the surface acts on, fanned like a small stack (each flies in from its tile), with name and size.
private struct ShelfTargetSummary: View {
    let items: [ShelfItem]
    let facts: [UUID: ShelfFileFacts]
    let namespace: Namespace.ID
    let isPrivate: Bool
    private var shelf: ShelfStore { ShelfStore.shared }

    var body: some View {
        let shown = Array(items.prefix(3))
        let locale = Localization.shared.locale
        VStack(spacing: 4) {
            ZStack {
                ForEach(Array(shown.enumerated().reversed()), id: \.element.id) { index, item in
                    preview(item)
                        .frame(width: 52, height: 52)
                        .matchedGeometryEffect(id: item.id, in: namespace)
                        .rotationEffect(.degrees(Double(index) * (index % 2 == 0 ? 7 : -7)))
                        .offset(x: CGFloat(index) * (index % 2 == 0 ? 6 : -6), y: CGFloat(index) * -2)
                }
            }
            .frame(width: 80, height: 60)
            Text(title)
                .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1).truncationMode(.middle)
            if let meta = meta(locale: locale) {
                Text(meta).font(.system(size: 9.5, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.5)).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(meta(locale: locale) ?? "")
    }

    private var title: String {
        if items.count == 1 { return isPrivate ? items[0].url.pathExtension.uppercased() : items[0].name }
        return String(format: L("transform.files"), items.count)
    }

    /// "PNG · 1,2 MB" for one file, the total for several.
    private func meta(locale: Locale) -> String? {
        let bytes = items.compactMap { facts[$0.id]?.bytes }
        let size = bytes.isEmpty ? nil : bytes.reduce(0, +).formatted(ByteCountFormatStyle(style: .file, locale: locale))
        if items.count == 1 {
            let ext = items[0].url.pathExtension.uppercased()
            return [isPrivate ? nil : (ext.isEmpty ? nil : ext), size].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
        }
        return size
    }

    @ViewBuilder private func preview(_ item: ShelfItem) -> some View {
        if !isPrivate, let image = shelf.thumbnails[item.id] {
            Image(nsImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
        } else {
            Image(nsImage: ShelfStore.icon(for: item)).resizable().scaledToFit()
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Lossy image quality as three segments; the choice slides between them.
private struct ShelfQualityControl: View {
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection
    private var transformer: ShelfTransformer { ShelfTransformer.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(L("transform.quality"), systemImage: "dial.medium")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55))
                .accessibilityHidden(true)
            HStack(spacing: 2) {
                ForEach(TransformQuality.allCases, id: \.self) { quality in
                    let on = transformer.quality == quality
                    Button {
                        guard !controls.previewOnly else { return }
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { transformer.quality = quality }
                    } label: {
                        Text(L("transform.quality.\(quality.rawValue)"))
                            .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(on ? Color.black : Color.white.opacity(0.75))
                            .padding(.horizontal, 10).frame(height: 26)
                            .background {
                                if on { Capsule().fill(Color.white).matchedGeometryEffect(id: "quality", in: selection) }
                            }
                            .contentShape(Capsule())
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .focusable(controls.keyboardActive)
                    .accessibilityLabel(L("transform.quality.\(quality.rawValue)"))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.08), in: Capsule())
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("transform.quality"))
    }
}

/// Tiles slide in from the right one after another.
private struct TileEntrance: ViewModifier {
    let shown: Bool
    let index: Int
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : 24)
            .animation(.spring(response: 0.38, dampingFraction: 0.78).delay(0.04 + 0.04 * Double(index)), value: shown)
    }
}

/// Over a tile's thumbnail: progress ring or spinner while working (hover to cancel), then a check or a warning.
struct ShelfTransformStatus: View {
    let item: ShelfItem
    let hovered: Bool
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var transformer: ShelfTransformer { ShelfTransformer.shared }

    var body: some View {
        Group {
            switch transformer.phases[item.id] {
            case .running(let value)?:
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.55))
                    if hovered && !controls.previewOnly {
                        Button { transformer.cancel(item) } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                                .frame(width: 30, height: 30).contentShape(Circle())
                        }
                        .buttonStyle(NotchControlStyle(shape: .circle))
                        .accessibilityLabel(L("action.cancel"))
                    }
                    if let value {
                        Circle().stroke(Color.white.opacity(0.2), lineWidth: 3)
                        Circle().trim(from: 0, to: max(0.02, value))
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .linear(duration: 0.25), value: value)
                    } else if !hovered {
                        ShelfSpinner()
                    }
                }
                .frame(width: 34, height: 34)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .transition(.scale(scale: 0.7).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("transform.running"))
                .accessibilityValue(value.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")
            case .done?:
                badge("checkmark.circle.fill", color: .green)
                    .accessibilityLabel(L("transform.done"))
            case .failed?:
                badge("exclamationmark.triangle.fill", color: .orange)
                    .accessibilityHidden(true)
            case nil:
                EmptyView()
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: transformer.phases[item.id])
    }

    private func badge(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, color)
            .symbolEffect(.bounce, options: .nonRepeating, value: symbol)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .transition(.scale(scale: 0.6).combined(with: .opacity))
    }
}

/// Waiting-for-work arc; turns only while shown and stands still in previews and with Reduce Motion.
private struct ShelfSpinner: View {
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ambientAnimation) private var ambient
    @State private var turning = false

    var body: some View {
        let animate = !controls.stillFrame && !reduceMotion && ambient
        ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: 3)
            Circle().trim(from: 0, to: 0.28)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(turning ? 360 : 0))
                .animation(animate ? .linear(duration: 0.9).repeatForever(autoreverses: false) : nil, value: turning)
        }
        .onChange(of: animate, initial: true) { _, animate in turning = animate }
        .accessibilityHidden(true)
    }
}
