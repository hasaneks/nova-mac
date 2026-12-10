import Foundation
import Testing
import NovaCore

@Test func keyClassifierMapsOnlyFourClasses() {
    #expect(KeyClassifier.classify(keyCode: 0x31) == .space)
    #expect(KeyClassifier.classify(keyCode: 0x24) == .returnKey)
    #expect(KeyClassifier.classify(keyCode: 0x4C) == .returnKey)
    #expect(KeyClassifier.classify(keyCode: 0x33) == .delete)
    #expect(KeyClassifier.classify(keyCode: 0x75) == .delete)
    // Letters, digits, arrows and function keys are all one class.
    for code in [0x00, 0x0C, 0x12, 0x7B, 0x7A, 0x35, 0xFF] {
        #expect(KeyClassifier.classify(keyCode: code) == .normal)
    }
}

@Test func modifierPhaseFollowsItsFlag() {
    let shift: UInt64 = 0x0002_0000, command: UInt64 = 0x0010_0000
    #expect(KeyClassifier.modifierPhase(keyCode: 0x38, flags: shift) == .down)
    #expect(KeyClassifier.modifierPhase(keyCode: 0x38, flags: 0) == .up)
    #expect(KeyClassifier.modifierPhase(keyCode: 0x3C, flags: shift | command) == .down)
    #expect(KeyClassifier.modifierPhase(keyCode: 0x37, flags: shift) == .up)
    #expect(KeyClassifier.modifierPhase(keyCode: 0x39, flags: 0) == .down)
    #expect(KeyClassifier.modifierPhase(keyCode: 0x00, flags: shift) == nil)
}

@Test func keyFilterDropsAutorepeatAndFloods() {
    var filter = KeyEventFilter()
    var ok = filter.accept(.normal, .down, isAutorepeat: false, at: 1); #expect(ok)
    ok = filter.accept(.normal, .down, isAutorepeat: true, at: 1.5); #expect(!ok)
    ok = filter.accept(.normal, .down, isAutorepeat: false, at: 1.003); #expect(!ok)
    // Another class or phase in the same instant still sounds.
    ok = filter.accept(.space, .down, isAutorepeat: false, at: 1.003); #expect(ok)
    ok = filter.accept(.normal, .up, isAutorepeat: false, at: 1.004); #expect(ok)
    ok = filter.accept(.normal, .down, isAutorepeat: false, at: 1.02); #expect(ok)
    ok = filter.accept(.normal, .down, isAutorepeat: false, at: .nan); #expect(!ok)
}

private func context(app: String? = "com.apple.TextEdit", hour: Int = 12, call: String? = nil,
                     quiet: RoutineQuietHours = .init(enabled: true, startMinute: 22 * 60, endMinute: 7 * 60)) -> (KeySoundContext, Calendar) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
    let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: hour, minute: 30))!
    return (KeySoundContext(frontmostBundleID: app, date: date, callApp: call, quietHours: quiet), calendar)
}

@Test func keySoundRulesInOrder() {
    var preferences = KeySoundPreferences(enabled: true, muteDuringCalls: true)
    var (value, calendar) = context()
    #expect(preferences.muteReason(value, calendar: calendar) == nil)
    #expect(KeySoundPreferences().muteReason(value, calendar: calendar) == .disabled)

    preferences.exclude("com.apple.TextEdit")
    #expect(preferences.muteReason(value, calendar: calendar) == .excludedApp)
    preferences.include("com.apple.TextEdit")

    (value, calendar) = context(hour: 23)
    #expect(preferences.muteReason(value, calendar: calendar) == .quietHours)
    preferences.respectQuietHours = false
    #expect(preferences.muteReason(value, calendar: calendar) == nil)

    (value, calendar) = context(call: "us.zoom.xos")
    #expect(preferences.muteReason(value, calendar: calendar) == .call)
    preferences.muteDuringCalls = false
    #expect(preferences.muteReason(value, calendar: calendar) == nil)

    // No frontmost app is never treated as excluded.
    (value, calendar) = context(app: nil)
    #expect(preferences.muteReason(value, calendar: calendar) == nil)
}

@Test func keySoundExclusionListStaysCleanAndCapped() {
    var preferences = KeySoundPreferences(excludedBundleIDs: ["a.b", "a.b", "", "bad id", "c.d"])
    #expect(preferences.excludedBundleIDs == ["a.b", "c.d"])
    preferences.exclude("a.b")
    preferences.exclude("x\n")
    #expect(preferences.excludedBundleIDs == ["a.b", "c.d"])
    for index in 0..<200 { preferences.exclude("app.\(index)") }
    #expect(preferences.excludedBundleIDs.count == KeySoundPreferences.maxExcludedApps)
    #expect((try? preferences.validate()) != nil)
}

@Test func keySoundPreferencesDecodeOlderAndPartialData() throws {
    let defaults = try JSONDecoder().decode(KeySoundPreferences.self, from: Data("{}".utf8))
    #expect(defaults == KeySoundPreferences())
    #expect(!defaults.enabled)
    // The call rule is off unless a document turned it on; a saved value is kept.
    #expect(!defaults.muteDuringCalls)
    #expect(!KeySoundPreferences().muteDuringCalls)
    #expect(try JSONDecoder().decode(KeySoundPreferences.self, from: Data(#"{"muteDuringCalls":true}"#.utf8)).muteDuringCalls)
    let partial = try JSONDecoder().decode(KeySoundPreferences.self, from: Data(#"{"enabled":true,"pack":"future","volume":7,"outputDeviceUID":""}"#.utf8))
    #expect(partial.enabled)
    #expect(partial.pack == .tactile)
    #expect(partial.volume == 1)
    #expect(partial.outputDeviceUID == nil)

    var preferences = KeySoundPreferences(enabled: true, pack: .typewriter, volume: 0.3, outputDeviceUID: "BuiltInSpeakerDevice",
                                          excludedBundleIDs: ["com.apple.Terminal"], muteDuringCalls: false)
    preferences.respectQuietHours = false
    let restored = try JSONDecoder().decode(KeySoundPreferences.self, from: JSONEncoder().encode(preferences))
    #expect(restored == preferences)
}

@Test func documentWithoutKeySoundMigratesToDefaultOff() throws {
    var document = NovaDocument()
    document.keySound = KeySoundPreferences(enabled: true, pack: .clicky)
    let data = try JSONEncoder().encode(document)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["keySound"] != nil)
    #expect(try JSONDecoder().decode(NovaDocument.self, from: data).keySound.pack == .clicky)
    object.removeValue(forKey: "keySound")
    var older = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(older.keySound == KeySoundPreferences())
    try older.validate()
    // A damaged block never loses the rest of the document.
    object["keySound"] = "broken"
    let damaged = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(damaged.keySound == KeySoundPreferences())
}

@Test func jitterStaysInRange() {
    let pitches = (0..<KeySoundJitter.variantCount).map(KeySoundJitter.pitch(variant:))
    #expect(Set(pitches).count == KeySoundJitter.variantCount)
    #expect(pitches.allSatisfy { abs($0 - 1) <= KeySoundJitter.pitchSpread + 1e-9 })
    #expect(abs(pitches.reduce(0, +) / Double(pitches.count) - 1) < 1e-9)
    #expect(KeySoundJitter.pitch(variant: 99) == pitches.last)
    #expect(KeySoundJitter.variantCount == 6)
    let gains = (0..<KeySoundJitter.variantCount).map(KeySoundJitter.gainDB(variant:))
    #expect(Set(gains).count == gains.count)
    #expect(gains.allSatisfy { abs($0) <= KeySoundJitter.gainSpreadDB + 1e-9 })
    #expect(gains.max() == KeySoundJitter.gainSpreadDB && gains.min() == -KeySoundJitter.gainSpreadDB)
    #expect((0..<KeySoundJitter.variantCount).allSatisfy { (0...1).contains(KeySoundJitter.timing(variant: $0)) })
    for unit in [0, 0.25, 0.5, 0.999, 1, -3, .nan] {
        #expect(KeySoundJitter.volumeRange.contains(KeySoundJitter.volume(unit: unit)))
        #expect((0..<KeySoundJitter.variantCount).contains(KeySoundJitter.variant(unit: unit)))
    }
}

@Test func synthesisIsDeterministicNonSilentAndUnclipped() {
    let rate = 48_000.0
    for pack in KeySoundPack.allCases {
        for key in KeyClass.allCases {
            for phase in KeyPhase.allCases {
                for variant in 0..<KeySoundJitter.variantCount {
                    let render = KeySoundSynthesis.render(pack: pack, key: key, phase: phase, variant: variant, sampleRate: rate)
                    let duration = Double(render.frameCount) / rate
                    #expect(render.left.count == render.right.count)
                    #expect(KeySoundSynthesis.durationRange.contains(duration), "\(pack) \(key) \(phase) \(duration)")
                    // Normalized to the target, never above −3 dBFS.
                    let target = KeySoundSynthesis.targetPeak(key: key, phase: phase, variant: variant)
                    #expect(abs(render.peak - target) < 0.001, "\(pack) \(key) \(phase) peak \(render.peak)")
                    #expect(render.peak <= KeySoundSynthesis.peak + 1e-6)
                    let mono = render.mono
                    let rms = (mono.reduce(Float(0)) { $0 + $1 * $1 } / Float(mono.count)).squareRoot()
                    #expect(rms > 0.003, "\(pack) \(key) \(phase) rms \(rms)")
                    #expect(render.left.last == 0 && render.right.last == 0)
                }
            }
        }
    }
    let a = KeySoundSynthesis.render(pack: .clicky, key: .normal, phase: .down, variant: 0, sampleRate: rate)
    #expect(a == KeySoundSynthesis.render(pack: .clicky, key: .normal, phase: .down, variant: 0, sampleRate: rate))
    let b = KeySoundSynthesis.render(pack: .clicky, key: .normal, phase: .down, variant: 3, sampleRate: rate)
    let c = KeySoundSynthesis.render(pack: .clicky, key: .normal, phase: .down, variant: 0, sampleRate: rate, seed: 7)
    #expect(a != b)
    #expect(a != c)
    #expect(KeySoundSynthesis.render(pack: .linear, key: .normal, phase: .down, variant: 0, sampleRate: 0).isEmpty)
    // Releases are quieter than presses; the space bar is the loudest.
    #expect(KeySoundSynthesis.level(key: .normal, phase: .up) < KeySoundSynthesis.level(key: .normal, phase: .down))
    #expect(KeySoundSynthesis.level(key: .space, phase: .down) == KeyClass.allCases.map { KeySoundSynthesis.level(key: $0, phase: .down) }.max())
}

@Test func stereoPositionFollowsKeyClassOnly() {
    #expect(KeySoundSynthesis.pan(.space) == 0 && KeySoundSynthesis.pan(.normal) == 0)
    #expect(KeySoundSynthesis.pan(.delete) > 0 && KeySoundSynthesis.pan(.returnKey) > KeySoundSynthesis.pan(.delete))
    func energy(_ samples: [Float]) -> Float { samples.reduce(0) { $0 + $1 * $1 } }
    let space = KeySoundSynthesis.render(pack: .tactile, key: .space, phase: .down, variant: 0, sampleRate: 48_000)
    #expect(abs(energy(space.left) / energy(space.right) - 1) < 0.3)
    let enter = KeySoundSynthesis.render(pack: .tactile, key: .returnKey, phase: .down, variant: 0, sampleRate: 48_000)
    #expect(energy(enter.right) > energy(enter.left) * 1.5)
    // Dry, a centered key is the same on both sides; the room is not identical on both sides.
    #expect(space.left == space.right)
    let room = KeySoundSynthesis.render(pack: .tactile, key: .space, phase: .down, variant: 0, sampleRate: 48_000, roomEcho: true)
    #expect(room.left != room.right)
}

@Test func spaceBarHasStabilizerRattleAndLowerBody() {
    let rate = 48_000.0
    let normal = KeySoundSynthesis.render(pack: .linear, key: .normal, phase: .down, variant: 0, sampleRate: rate).mono
    let space = KeySoundSynthesis.render(pack: .linear, key: .space, phase: .down, variant: 0, sampleRate: rate).mono
    #expect(space.count > normal.count)
    #expect(KeySoundAnalysis.spectralCentroid(space, sampleRate: rate) != KeySoundAnalysis.spectralCentroid(normal, sampleRate: rate))
}

@Test func spectralCentroidFindsAToneAndPacksDiffer() {
    let rate = 48_000.0
    let tone = (0..<4800).map { Float(sin(2 * Double.pi * 1000 * Double($0) / rate)) }
    #expect(abs(KeySoundAnalysis.spectralCentroid(tone, sampleRate: rate) - 1000) < 50)
    #expect(KeySoundAnalysis.spectralCentroid([], sampleRate: rate) == 0)
    func centroid(_ pack: KeySoundPack) -> Double {
        (0..<KeySoundJitter.variantCount).map {
            KeySoundAnalysis.spectralCentroid(KeySoundSynthesis.render(pack: pack, key: .normal, phase: .down, variant: $0, sampleRate: rate).mono, sampleRate: rate)
        }.reduce(0, +) / Double(KeySoundJitter.variantCount)
    }
    let thock = centroid(.linear), tactile = centroid(.tactile), clicky = centroid(.clicky), typewriter = centroid(.typewriter)
    // Thock is the deepest, clicky the brightest.
    #expect(thock < tactile && tactile < clicky)
    #expect(thock < typewriter)
}

@Test func volumeSliderIsPerceptual() {
    #expect(KeySoundVolume.gain(0) == 0)
    #expect(KeySoundVolume.gain(.nan) == 0)
    #expect(abs(KeySoundVolume.gain(1) - 1) < 1e-6)
    #expect(abs(KeySoundVolume.gain(1.5) - 1) < 1e-6)
    // Half the slider is −15 dB; equal steps are equal dB steps.
    #expect(abs(KeySoundVolume.gain(0.5) - 0.1778) < 1e-4)
    let steps = stride(from: 0.1, through: 1, by: 0.1).map { 20 * log10(Double(KeySoundVolume.gain($0))) }
    for (low, high) in zip(steps, steps.dropFirst()) { #expect(abs(high - low - 3) < 0.01) }
}

@Test func callNeedsADuplexCommunicationApp() {
    typealias P = AudioProcessActivity
    // A VM, a dictation app or a recorder holding the microphone is never a call.
    #expect(KeySoundCallDetector.callApp([P(bundleID: "org.qemu.qemu-system", runningInput: true, runningOutput: true),
                                          P(bundleID: "com.superwhisper.macos", runningInput: true, runningOutput: false),
                                          P(bundleID: "com.apple.VoiceMemos", runningInput: true, runningOutput: true)]) == nil)
    // Zoom recording only, or only playing, is not a call.
    #expect(KeySoundCallDetector.callApp([P(bundleID: "us.zoom.xos", runningInput: true, runningOutput: false)]) == nil)
    #expect(KeySoundCallDetector.callApp([P(bundleID: "us.zoom.xos", runningInput: false, runningOutput: true)]) == nil)
    #expect(KeySoundCallDetector.callApp([P(bundleID: "us.zoom.xos", runningInput: true, runningOutput: true)]) == "us.zoom.xos")
    // A browser hosting a meeting: capture and playback in helper processes count for the browser.
    #expect(KeySoundCallDetector.callApp([P(bundleID: "com.google.Chrome.helper", runningInput: true, runningOutput: false),
                                          P(bundleID: "com.google.Chrome.helper.audio", runningInput: false, runningOutput: true)]) == "com.google.Chrome")
    // WebKit's shared GPU process stands for Safari only while Safari runs.
    #expect(KeySoundCallDetector.callApp([P(bundleID: "com.apple.WebKit.GPU", runningInput: true, runningOutput: true)],
                                         safariRunning: true) == "com.apple.Safari")
    #expect(KeySoundCallDetector.callApp([P(bundleID: "com.apple.WebKit.GPU", runningInput: true, runningOutput: true)]) == nil)
    #expect(KeySoundCallDetector.callApp([P(bundleID: "com.apple.Safari", runningInput: true, runningOutput: true)]) == "com.apple.Safari")
    #expect(KeySoundCallDetector.callApp([P(bundleID: "com.apple.avconferenced", runningInput: true, runningOutput: true)]) == "com.apple.FaceTime")
    // Input in one app and output in another is not one call.
    #expect(KeySoundCallDetector.callApp([P(bundleID: "us.zoom.xos", runningInput: true, runningOutput: false),
                                          P(bundleID: "com.hnc.Discord", runningInput: false, runningOutput: true)]) == nil)
    // Nova's own process never counts.
    #expect(KeySoundCallDetector.callApp([P(bundleID: "com.apple.Safari", isOwn: true, runningInput: true, runningOutput: true)]) == nil)
    // Prefixes match whole components only.
    #expect(KeySoundCallDetector.communicationApp(for: "com.microsoft.teams2") == "com.microsoft.teams2")
    #expect(KeySoundCallDetector.communicationApp(for: "com.microsoft.teamsX") == nil)
    #expect(KeySoundCallDetector.communicationApp(for: "com.google.ChromeRemoteDesktop") == nil)
    #expect(KeySoundCallDetector.communicationApp(for: "") == nil)
}

@Test func browserCallNeedsContinuousDuplex() {
    var hysteresis = KeySoundCallHysteresis()
    // A communication app counts at once.
    #expect(hysteresis.update("us.zoom.xos", at: 10) == ("us.zoom.xos", nil))
    #expect(hysteresis.update(nil, at: 11) == (nil, nil))
    // A browser waits for three continuous seconds and says when to look again.
    #expect(hysteresis.update("com.google.Chrome", at: 20) == (nil, 23))
    #expect(hysteresis.update("com.google.Chrome", at: 22.9) == (nil, 23))
    #expect(hysteresis.update("com.google.Chrome", at: 23) == ("com.google.Chrome", nil))
    #expect(hysteresis.update("com.google.Chrome", at: 60) == ("com.google.Chrome", nil))
    // A gap restarts the hold; so does a different browser.
    #expect(hysteresis.update(nil, at: 61) == (nil, nil))
    #expect(hysteresis.update("com.google.Chrome", at: 62) == (nil, 65))
    #expect(hysteresis.update("com.apple.Safari", at: 64) == (nil, 67))
    #expect(hysteresis.update("com.apple.Safari", at: 67.5) == ("com.apple.Safari", nil))
    // A real app taking over from a held browser counts at once.
    #expect(hysteresis.update("com.apple.FaceTime", at: 68) == ("com.apple.FaceTime", nil))
}

@Test func keySoundReroutesOnlyWhenSavedDeviceReturns() {
    #expect(KeySoundRouting.shouldReroute(savedUID: "usb", routedUID: nil, availableUIDs: ["built-in", "usb"]))
    #expect(!KeySoundRouting.shouldReroute(savedUID: "usb", routedUID: nil, availableUIDs: ["built-in"]))
    #expect(!KeySoundRouting.shouldReroute(savedUID: "usb", routedUID: "usb", availableUIDs: ["usb"]))
    #expect(!KeySoundRouting.shouldReroute(savedUID: nil, routedUID: nil, availableUIDs: ["usb"]))
}

@Test func privacyDemandSkipsCameraForCallRuleOnly() {
    let callOnly = PrivacySignalDemand(notchOn: false, keySoundNeedsMicrophone: true)
    #expect(callOnly.microphone && !callOnly.camera && callOnly.output)
    let notch = PrivacySignalDemand(notchOn: true, keySoundNeedsMicrophone: false)
    #expect(notch.microphone && notch.camera && !notch.output)
    let both = PrivacySignalDemand(notchOn: true, keySoundNeedsMicrophone: true)
    #expect(both.microphone && both.camera && both.output)
    let none = PrivacySignalDemand(notchOn: false, keySoundNeedsMicrophone: false)
    #expect(!none.microphone && !none.camera && !none.output)
}

@Test func listenerDemandStaysActiveUntilLastClientLeaves() {
    var demand = ListenerDemand<String>()
    var changed: Bool
    changed = demand.set("notch", needed: true); #expect(changed)
    changed = demand.set("settings", needed: true); #expect(!changed)
    changed = demand.set("settings", needed: true); #expect(!changed)
    changed = demand.set("notch", needed: false); #expect(!changed)
    #expect(demand.isActive)
    changed = demand.set("settings", needed: false); #expect(changed)
    #expect(!demand.isActive)
    changed = demand.set("settings", needed: false); #expect(!changed)
}

@Test func listenerDemandCountsViews() {
    var demand = ListenerDemand<String>()
    var changed: Bool
    changed = demand.retain("view"); #expect(changed)
    changed = demand.retain("view"); #expect(!changed)
    changed = demand.release("view"); #expect(!changed)
    #expect(demand.isActive)
    changed = demand.release("view"); #expect(changed)
    changed = demand.release("view"); #expect(!changed)
    #expect(!demand.isActive)
    demand.set("notch", needed: true)
    demand.retain("view")
    changed = demand.set("notch", needed: false); #expect(!changed)
    changed = demand.release("view"); #expect(changed)
}

@Test func listenModePrefersInputMonitoring() {
    #expect(KeyListenMode.preferred(inputMonitoring: true, accessibility: true) == .inputMonitoring)
    #expect(KeyListenMode.preferred(inputMonitoring: true, accessibility: false) == .inputMonitoring)
    #expect(KeyListenMode.preferred(inputMonitoring: false, accessibility: true) == .accessibility)
    #expect(KeyListenMode.preferred(inputMonitoring: false, accessibility: false) == .none)
}

@Test func tallyCountsWithoutKeyDetails() {
    var tally = KeySoundTally()
    #expect(tally.isEmpty)
    for _ in 0..<4 { tally.noteReceived() }
    tally.noteFiltered()
    tally.noteMuted(.call); tally.noteMuted(.call)
    tally.notePlayed(rendered: true)
    #expect(!tally.isEmpty)
    #expect(tally.summary == "received=4 filtered=1 played=1 failed=0 muted: disabled=0 excludedApp=0 quietHours=0 call=2 paused=0")
    tally.notePlayed(rendered: false)
    #expect(tally.failed == 1)
    #expect(KeySoundTally().summary.hasPrefix("received=0 "))
}

@Test func modifierSoundsDefaultOffAndMigrate() throws {
    #expect(!KeySoundPreferences().modifierSounds)
    // Saved before the option existed: everything else is kept, modifiers stay silent.
    let older = try JSONDecoder().decode(KeySoundPreferences.self,
                                         from: Data(#"{"enabled":true,"pack":"clicky","volume":0.4,"respectQuietHours":false}"#.utf8))
    #expect(older.enabled && older.pack == .clicky && older.volume == 0.4 && !older.respectQuietHours)
    #expect(!older.modifierSounds)
    #expect(!(try JSONDecoder().decode(KeySoundPreferences.self, from: Data(#"{"modifierSounds":"yes"}"#.utf8))).modifierSounds)
    var preferences = KeySoundPreferences(enabled: true)
    preferences.modifierSounds = true
    #expect(try JSONDecoder().decode(KeySoundPreferences.self, from: JSONEncoder().encode(preferences)).modifierSounds)
}

@Test func modifierClassIsQuieterAndLower() {
    #expect(KeySoundSynthesis.level(key: .modifier, phase: .down) < KeySoundSynthesis.level(key: .normal, phase: .down) * 0.6)
    #expect(KeySoundSynthesis.level(key: .modifier, phase: .up) < KeySoundSynthesis.level(key: .modifier, phase: .down))
    for pack in KeySoundPack.allCases {
        let letter = KeySoundSynthesis.render(pack: pack, key: .normal, phase: .down, variant: 0, sampleRate: 48_000)
        let modifier = KeySoundSynthesis.render(pack: pack, key: .modifier, phase: .down, variant: 0, sampleRate: 48_000)
        #expect(!modifier.isEmpty && modifier.peak < letter.peak)
        #expect(KeySoundAnalysis.spectralCentroid(modifier.mono, sampleRate: 48_000)
                < KeySoundAnalysis.spectralCentroid(letter.mono, sampleRate: 48_000))
    }
}

@Test func keyBeepPolicyTakesOnlyPlainPrintableKeys() {
    func swallows(_ code: Int, _ characters: String?, command: Bool = false, control: Bool = false,
                  text: Bool = false, claimed: Bool = false) -> Bool {
        KeyBeepPolicy.swallows(keyCode: code, characters: characters, command: command, control: control,
                               textInputFocused: text, typingClaimed: claimed)
    }
    #expect(swallows(0x00, "a"))
    #expect(swallows(0x2B, ","))
    #expect(swallows(0x21, "ğ"))
    #expect(swallows(0x12, "1"))
    // Shortcuts, text input and the clipboard search keep their keys.
    #expect(!swallows(0x08, "c", command: true))
    #expect(!swallows(0x0C, "q", control: true))
    #expect(!swallows(0x00, "a", text: true))
    #expect(!swallows(0x00, "a", claimed: true))
    // Navigation, editing and function keys always pass.
    for code in [0x24, 0x4C, 0x30, 0x31, 0x35, 0x33, 0x75, 0x7B, 0x7C, 0x7D, 0x7E, 0x73, 0x77, 0x74, 0x79] {
        #expect(!swallows(code, "x"))
    }
    #expect(!swallows(0x7A, "\u{F704}"))
    #expect(!swallows(0x60, "\u{F708}"))
    #expect(!swallows(0x00, nil))
    #expect(!swallows(0x00, ""))
    #expect(!swallows(0x00, "ab"))
}

@Test func pressOnlyAndRoomEchoDefaultsAndDecode() throws {
    let defaults = KeySoundPreferences()
    #expect(defaults.pressOnly && !defaults.roomEcho)
    // Saved before the options existed: press only, dry.
    let old = try JSONDecoder().decode(KeySoundPreferences.self, from: Data(#"{"enabled":true,"pack":"typewriter","volume":0.14}"#.utf8))
    #expect(old.pressOnly && !old.roomEcho && old.pack == .typewriter)
    let broken = try JSONDecoder().decode(KeySoundPreferences.self, from: Data(#"{"pressOnly":"x","roomEcho":3}"#.utf8))
    #expect(broken.pressOnly && !broken.roomEcho)
    var custom = KeySoundPreferences(enabled: true, pressOnly: false, roomEcho: true)
    #expect(try JSONDecoder().decode(KeySoundPreferences.self, from: JSONEncoder().encode(custom)) == custom)
    // Which events sound.
    #expect(custom.sounds(.normal, .up) && !custom.sounds(.modifier, .down))
    custom.pressOnly = true; custom.modifierSounds = true
    #expect(custom.sounds(.normal, .down) && !custom.sounds(.normal, .up))
    #expect(custom.sounds(.modifier, .down) && !custom.sounds(.modifier, .up))
}

@Test func pauseCountsDownAndEnds() {
    let pause = KeySoundPause(from: 100)
    #expect(pause.isActive(at: 100) && pause.remaining(at: 100) == 10)
    #expect(pause.remaining(at: 100.2) == 10 && pause.remaining(at: 109.1) == 1)
    #expect(!pause.isActive(at: 110) && pause.remaining(at: 110) == 0)
    #expect(!pause.isActive(at: .nan))
}

@Test func typewriterPressIsOneSound() {
    let rate = 48_000.0
    for key in KeyClass.allCases {
        for variant in 0..<KeySoundJitter.variantCount {
            let press = KeySoundSynthesis.render(pack: .typewriter, key: key, phase: .down, variant: variant, sampleRate: rate)
            #expect(KeySoundAnalysis.onsets(press.mono, sampleRate: rate).count == 1, "\(key) \(variant)")
        }
    }
    // No bell: the return press is no longer than a space press.
    #expect(KeySoundSynthesis.duration(pack: .typewriter, key: .returnKey, phase: .down)
            <= KeySoundSynthesis.duration(pack: .typewriter, key: .space, phase: .down))
}

@Test func onsetsSeparateDistinctStrikes() {
    let rate = 48_000.0
    func click(at start: Int, into samples: inout [Float], gain: Float) {
        for index in 0..<480 where start + index < samples.count {
            samples[start + index] += gain * Float(exp(-Double(index) / 48) * sin(Double(index) * 0.7))
        }
    }
    var one = [Float](repeating: 0, count: 9600)
    click(at: 0, into: &one, gain: 1)
    click(at: 240, into: &one, gain: 0.6) // 5 ms later: fused
    #expect(KeySoundAnalysis.onsets(one, sampleRate: rate).count == 1)
    var two = one
    click(at: 2880, into: &two, gain: 0.7) // 60 ms later: a second sound
    #expect(KeySoundAnalysis.onsets(two, sampleRate: rate).count == 2)
    #expect(KeySoundAnalysis.onsets([], sampleRate: rate).isEmpty)
}
