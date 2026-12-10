import CoreAudio
import Foundation
import Testing
import NovaCore

@Test func appVolumeDefaultsNeedNoTap() {
    let settings = AppVolumeSettings()
    #expect(settings.volume(for: "com.example.player") == 1)
    #expect(!settings.isMuted("com.example.player"))
    #expect(!settings.needsTap("com.example.player"))
    #expect(settings.gain(for: "com.example.player") == 1)
}

@Test func appVolumeClampsAndDropsDefaultChoices() {
    var settings = AppVolumeSettings()
    settings.setVolume(4, for: "a")
    #expect(settings.volume(for: "a") == 2)
    settings.setVolume(-1, for: "a")
    #expect(settings.volume(for: "a") == 0)
    #expect(settings.needsTap("a"))
    settings.setVolume(.nan, for: "a")
    #expect(settings.volume(for: "a") == 1)
    #expect(!settings.needsTap("a"))
    #expect(settings.choices.isEmpty)
}

@Test func appVolumeMuteKeepsLevelAndGainIsZero() {
    var settings = AppVolumeSettings()
    settings.setVolume(0.4, for: "a")
    settings.toggleMute(for: "a")
    #expect(settings.isMuted("a"))
    #expect(settings.gain(for: "a") == 0)
    #expect(settings.volume(for: "a") == 0.4)
    settings.toggleMute(for: "a")
    #expect(settings.gain(for: "a") == 0.4)
    // Muting at 100 % still needs a tap; unmuting returns to default.
    settings.setMuted(true, for: "b")
    #expect(settings.needsTap("b"))
    settings.setMuted(false, for: "b")
    #expect(!settings.needsTap("b"))
}

@Test func appVolumeSliderUnmutesAndUnmuteRestoresSilentSlider() {
    var settings = AppVolumeSettings()
    settings.setMuted(true, for: "a")
    settings.setVolume(0.7, for: "a")
    #expect(!settings.isMuted("a"))
    settings.setVolume(0, for: "b")
    settings.setMuted(true, for: "b")
    settings.setMuted(false, for: "b")
    #expect(settings.volume(for: "b") == 1)
}

@Test func appVolumeRoundTripsAndToleratesBadData() throws {
    var settings = AppVolumeSettings()
    settings.setVolume(1.25, for: "a")
    settings.setMuted(true, for: "b")
    let restored = AppVolumeSettings.decoded(settings.encoded())
    #expect(restored == settings)
    #expect(AppVolumeSettings.decoded(Data("nope".utf8)) == AppVolumeSettings())
    #expect(AppVolumeSettings.decoded(nil) == AppVolumeSettings())
    let partial = AppVolumeSettings.decoded(Data(#"{"choices":{"a":{"volume":9},"b":{}}}"#.utf8))
    #expect(partial.volume(for: "a") == 2)
    #expect(partial.choices["b"] == nil)
}

@Test func appVolumeOwnerUsesLongestBundlePrefix() {
    let running = ["com.google.Chrome", "com.google", "com.spotify.client", ""]
    #expect(AppVolumeSettings.ownerBundleID(for: "com.google.Chrome.helper", runningApps: running) == "com.google.Chrome")
    #expect(AppVolumeSettings.ownerBundleID(for: "com.spotify.client", runningApps: running) == "com.spotify.client")
    #expect(AppVolumeSettings.ownerBundleID(for: "com.google.Chromebook", runningApps: ["com.google.Chrome"]) == "com.google.Chromebook")
    #expect(AppVolumeSettings.ownerBundleID(for: "org.example.tool", runningApps: running) == "org.example.tool")
}

@Test func appVolumeHelpersJoinTheirRegularApp() {
    let regular: Set = ["com.google.Chrome", "com.google.Chrome.canary", "com.anthropic.claudefordesktop", "com.spotify.client"]
    // Helpers run as UI-element apps; they never own a row themselves.
    let accessory: Set = ["com.google.Chrome.helper", "com.anthropic.claudefordesktop.helper", "com.example.menubarplayer"]
    func owner(_ id: String) -> String? { AppVolumeSettings.owner(for: id, regularApps: regular, accessoryApps: accessory) }
    #expect(owner("com.anthropic.claudefordesktop.helper") == "com.anthropic.claudefordesktop")
    #expect(owner("com.google.Chrome.helper") == "com.google.Chrome")
    #expect(owner("com.google.Chrome.helper.renderer") == "com.google.Chrome")
    #expect(owner("com.google.Chrome.canary.helper") == "com.google.Chrome.canary")
    #expect(owner("com.spotify.client") == "com.spotify.client")
    // A menu-bar app with no Dock owner keeps its own row; daemons get none.
    #expect(owner("com.example.menubarplayer") == "com.example.menubarplayer")
    #expect(owner("com.apple.audio.daemon") == nil)
    #expect(owner("com.google.Chromebook") == nil)
    #expect(owner("") == nil)
}

@Test func appVolumeBoostsToTwiceAndKeepsGainLinear() {
    var settings = AppVolumeSettings()
    settings.setVolume(1.8, for: "a")
    #expect(settings.gain(for: "a") == 1.8)
    settings.setVolume(2.6, for: "a")
    #expect(settings.gain(for: "a") == 2)
    settings.toggleMute(for: "a")
    #expect(settings.gain(for: "a") == 0)
}

@Test func appVolumeEqualizerNeedsTapOnlyWhenActive() {
    var settings = AppVolumeSettings()
    // Switched on but flat: stored, yet no tap or filter.
    settings.setEqualizerEnabled(true, for: "a")
    #expect(settings.choices["a"] != nil)
    #expect(!settings.needsTap("a"))
    settings.setEqualizer(Equalizer(low: 6), for: "a")
    #expect(settings.needsTap("a"))
    // Off keeps the bands for later, and needs no tap.
    settings.setEqualizerEnabled(false, for: "a")
    #expect(!settings.needsTap("a"))
    #expect(settings.equalizer(for: "a").low == 6)
    // Moving a band switches it back on.
    settings.setEqualizer(Equalizer(low: 6, high: -3), for: "a")
    #expect(settings.isEqualizerEnabled("a"))
    settings.setEqualizer(.flat, for: "a")
    settings.setEqualizerEnabled(false, for: "a")
    #expect(settings.choices.isEmpty)
    #expect(Equalizer(low: 40, mid: -40, high: .nan) == Equalizer(low: 12, mid: -12, high: 0))
}

@Test func appVolumeDecodesSettingsSavedBeforeEqualizer() throws {
    let old = AppVolumeSettings.decoded(Data(#"{"choices":{"a":{"volume":0.5,"muted":false},"b":{"muted":true}}}"#.utf8))
    #expect(old.volume(for: "a") == 0.5)
    #expect(old.equalizer(for: "a") == .flat)
    #expect(!old.isEqualizerEnabled("a"))
    #expect(old.isMuted("b"))
    var settings = AppVolumeSettings()
    settings.setEqualizer(Equalizer(low: 3, mid: -2, high: 4.5), for: "a")
    #expect(AppVolumeSettings.decoded(settings.encoded()) == settings)
    // A damaged EQ falls back to flat instead of dropping the whole choice.
    let damaged = AppVolumeSettings.decoded(Data(#"{"choices":{"a":{"volume":0.5,"equalizer":"x"}}}"#.utf8))
    #expect(damaged.volume(for: "a") == 0.5)
    #expect(damaged.equalizer(for: "a") == .flat)
}

@Test func biquadFlatIsIdentity() {
    let rate = 48_000.0
    let (low, mid, high) = Equalizer.flat.sections(sampleRate: rate)
    #expect(low == .identity && mid == .identity && high == .identity)
    var z1: Float = 0, z2: Float = 0
    for x: Float in [1, -0.5, 0.25, 0, 0.8] { #expect(Biquad.identity.process(x, &z1, &z2) == x) }
    // Bands at or above Nyquist pass through.
    #expect(Biquad.highShelf(frequency: 8_000, gainDB: 6, sampleRate: 8_000) == .identity)
}

@Test func biquadShelvesAndPeakHaveCookbookGains() {
    let rate = 48_000.0
    let boost = pow(10, 12.0 / 20)
    let low = Biquad.lowShelf(frequency: 100, gainDB: 12, sampleRate: rate)
    #expect(abs(low.magnitude(at: 1, sampleRate: rate) - boost) < 0.01)
    #expect(abs(low.magnitude(at: 10_000, sampleRate: rate) - 1) < 0.01)
    let high = Biquad.highShelf(frequency: 8_000, gainDB: -12, sampleRate: rate)
    #expect(abs(high.magnitude(at: 1, sampleRate: rate) - 1) < 0.01)
    #expect(abs(high.magnitude(at: 23_999, sampleRate: rate) - 1 / boost) < 0.01)
    let peak = Biquad.peaking(frequency: 1_000, gainDB: 6, sampleRate: rate)
    #expect(abs(peak.magnitude(at: 1_000, sampleRate: rate) - pow(10, 6.0 / 20)) < 0.01)
    #expect(abs(peak.magnitude(at: 1, sampleRate: rate) - 1) < 0.01)
    // Time domain: a DC signal settles at the low shelf's DC gain.
    var z1: Float = 0, z2: Float = 0, y: Float = 0
    for _ in 0..<20_000 { y = low.process(0.1, &z1, &z2) }
    #expect(abs(Double(y) - 0.1 * boost) < 0.005)
}

@Test func softLimiterIsUnityBelowKneeAndBounded() {
    #expect(SoftLimiter.apply(0.5) == 0.5)
    #expect(SoftLimiter.apply(-0.9) == -0.9)
    #expect(SoftLimiter.apply(2) <= 1 && SoftLimiter.apply(2) > 0.95)
    #expect(SoftLimiter.apply(-8) >= -1)
    #expect(SoftLimiter.apply(.infinity) <= 1)
    #expect(abs(SoftLimiter.apply(0.9001) - 0.9001) < 0.0001)
    #expect(SoftLimiter.apply(1.2) > SoftLimiter.apply(1.1))
}

@Test func meterMapsRMSToDecibelWindow() {
    #expect(AudioMeter.decibels(rms: 1) == 0)
    #expect(abs(AudioMeter.decibels(rms: 0.5) + 6.02) < 0.01)
    #expect(AudioMeter.fraction(rms: 1) == 1)
    #expect(AudioMeter.fraction(rms: 0) == 0)
    #expect(AudioMeter.fraction(rms: .nan) == 0)
    #expect(AudioMeter.fraction(rms: pow(10, -54.0 / 20) / 2) == 0)
    #expect(abs(AudioMeter.fraction(rms: pow(10, -27.0 / 20)) - 0.5) < 0.001)
    // Rises at once, falls at a fixed speed.
    #expect(AudioMeter.smoothed(previous: 0.2, next: 0.9, elapsed: 0.066) == 0.9)
    #expect(abs(AudioMeter.smoothed(previous: 0.9, next: 0, elapsed: 0.1) - 0.66) < 0.0001)
    #expect(AudioMeter.smoothed(previous: 0.1, next: 0, elapsed: 1) == 0)
}

@Test func transportCodesMapToIcons() {
    #expect(AudioTransport(code: kAudioDeviceTransportTypeBuiltIn) == .builtIn)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeBuiltIn, headphonesSource: true) == .headphones)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeBluetooth) == .bluetooth)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeBluetoothLE) == .bluetooth)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeUSB) == .usb)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeHDMI) == .hdmi)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeDisplayPort) == .displayPort)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeAirPlay) == .airPlay)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeThunderbolt) == .thunderbolt)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeAggregate) == .aggregate)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeAutoAggregate) == .aggregate)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeVirtual) == .virtual)
    #expect(AudioTransport(code: kAudioDeviceTransportTypeContinuityCaptureWired) == .continuity)
    #expect(AudioTransport(code: kAudioDeviceTransportTypePCI) == .other)
    #expect(AudioTransport.builtIn.symbol == "laptopcomputer")
    #expect(AudioTransport.airPlay.symbol == "airplayaudio")
    #expect(AudioTransport.hdmi.symbol == "tv")
    #expect(AudioTransport.aggregate.symbol == "square.stack.3d.up")
    #expect(AudioTransport.headphones.isLocal && !AudioTransport.usb.isLocal)
}

@Test func biquadFlushesDecayingStateToZero() {
    let low = Biquad.lowShelf(frequency: 100, gainDB: 12, sampleRate: 48_000)
    var z1: Float = 0, z2: Float = 0
    _ = low.process(1, &z1, &z2)
    for _ in 0..<2_000_000 where z1 != 0 || z2 != 0 { _ = low.process(0, &z1, &z2) }
    #expect(z1 == 0 && z2 == 0)
    #expect(Biquad.denormalFloor > 0 && Biquad.denormalFloor < 1e-10)
}

@Test func biquadInterpolationBlendsAndClamps() {
    let a = Biquad.peaking(frequency: 1_000, gainDB: -6, sampleRate: 48_000)
    let b = Biquad.peaking(frequency: 1_000, gainDB: 6, sampleRate: 48_000)
    #expect(Biquad.interpolated(from: a, to: b, fraction: 0) == a)
    #expect(Biquad.interpolated(from: a, to: b, fraction: 1) == b)
    #expect(Biquad.interpolated(from: a, to: b, fraction: 2) == b)
    #expect(Biquad.interpolated(from: a, to: b, fraction: -1) == a)
    let mid = Biquad.interpolated(from: a, to: b, fraction: 0.5)
    #expect(abs(mid.b0 - (a.b0 + b.b0) / 2) < 1e-6)
    // The blend stays a gentle filter in between: no gain beyond either end at the band centre.
    let gain = mid.magnitude(at: 1_000, sampleRate: 48_000)
    #expect(gain > a.magnitude(at: 1_000, sampleRate: 48_000) && gain < b.magnitude(at: 1_000, sampleRate: 48_000))
}

@Test func equalizerTransitionFadesSwitchesAndRampsMoves() {
    #expect(EqualizerTransition.between(wasOn: false, isOn: false, bandsChanged: true) == .off)

    let on = EqualizerTransition.between(wasOn: false, isOn: true, bandsChanged: true)
    #expect(on.runs && on.resetsState && !on.rampsCoefficients)
    #expect(on.mix(at: 0) == 0 && on.mix(at: 1) == 1 && on.mix(at: 0.5) == 0.5)

    let off = EqualizerTransition.between(wasOn: true, isOn: false, bandsChanged: false)
    #expect(off.runs && !off.resetsState && !off.rampsCoefficients)
    #expect(off.mix(at: 0) == 1 && off.mix(at: 1) == 0)

    let move = EqualizerTransition.between(wasOn: true, isOn: true, bandsChanged: true)
    #expect(move.runs && move.rampsCoefficients && !move.resetsState && move.mix(at: 0) == 1 && move.mix(at: 1) == 1)

    let steady = EqualizerTransition.between(wasOn: true, isOn: true, bandsChanged: false)
    #expect(steady.runs && !steady.rampsCoefficients)
}

@Test func equalizerFadeInHasNoStep() {
    // Fading in over one buffer: the first output sample equals the dry input, so switching never jumps.
    let section = Biquad.lowShelf(frequency: 100, gainDB: 12, sampleRate: 48_000)
    let transition = EqualizerTransition.between(wasOn: false, isOn: true, bandsChanged: false)
    var z1: Float = 0, z2: Float = 0
    let frames = 512
    var previous: Float = 0.5
    for frame in 0..<frames {
        let fraction = Float(frame) / Float(frames - 1)
        let wet = section.process(0.5, &z1, &z2)
        let out = 0.5 + (wet - 0.5) * transition.mix(at: fraction)
        if frame == 0 { #expect(abs(out - 0.5) < 1e-6) }
        #expect(abs(out - previous) < 0.05)
        previous = out
    }
}
