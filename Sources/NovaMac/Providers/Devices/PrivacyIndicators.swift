import AppKit
import CoreAudio
import CoreMediaIO
import Foundation
import Observation

/// Microphone and camera in use, from documented HAL and CoreMediaIO properties with listeners only.
/// Microphone: any other process whose Core Audio process object reports running input
/// (`kAudioProcessPropertyIsRunningInput`); the device-wide "running somewhere" flag stays on while
/// system speech detection listens and for duplex headsets that only play, so it is not used.
/// Call: a known communication app whose processes run input and output at once (`KeySoundCallDetector`),
/// from the same process objects' `kAudioProcessPropertyIsRunningOutput`, watched only while the call rule needs it.
/// A browser's duplex counts after it has lasted a few seconds (`KeySoundCallHysteresis`).
/// Camera: any video device reporting `kCMIODevicePropertyDeviceIsRunningSomewhere`.
@MainActor @Observable final class PrivacyIndicators {
    static let shared = PrivacyIndicators()

    private(set) var microphoneActive = false
    private(set) var cameraActive = false
    /// The communication app in a call (its main bundle ID), for the keyboard sound's call rule; nil otherwise.
    private(set) var callAppBundleID: String?

    @ObservationIgnored private var started = false
    @ObservationIgnored private var cameraStarted = false
    @ObservationIgnored private var outputWatched = false
    @ObservationIgnored private var hysteresis = KeySoundCallHysteresis()
    @ObservationIgnored private var recheckTask: Task<Void, Never>?
    @ObservationIgnored private var gallery = false
    @ObservationIgnored private var processes: Set<AudioObjectID> = []
    @ObservationIgnored private var cameras: Set<CMIOObjectID> = []
    private static let ownPID = ProcessInfo.processInfo.processIdentifier
    /// Always-listening system speech services; macOS does not show its own indicator for them either.
    private static let ignoredBundlePrefixes = ["com.apple.corespeech", "com.apple.assistant", "com.apple.siri",
                                                "com.apple.SpeechRecognitionCore", "com.apple.accessibility.heard"]

    /// The microphone always; the camera only when `camera` (the keyboard sound's call rule needs no camera);
    /// per-process output only when `output` (only the call rule reads it).
    func start(camera: Bool = true, output: Bool = false) {
        guard !gallery else { return }
        if !started {
            started = true
            outputWatched = output
            var processList = HAL.address(kAudioHardwarePropertyProcessObjectList)
            AudioObjectAddPropertyListener(HAL.system, &processList, privacyAudioListener, nil)
            processesChanged()
        } else if output != outputWatched {
            setOutputWatched(output)
        }
        if camera { startCamera() } else { stopCamera() }
    }

    func stop() {
        stopCamera()
        guard started else { return }
        started = false
        var processList = HAL.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectRemovePropertyListener(HAL.system, &processList, privacyAudioListener, nil)
        for process in processes { unwatch(process) }
        processes.removeAll()
        outputWatched = false
        recheckTask?.cancel(); recheckTask = nil
        hysteresis = KeySoundCallHysteresis()
        microphoneActive = false
        callAppBundleID = nil
    }

    private func startCamera() {
        guard !cameraStarted else { return }
        cameraStarted = true
        var cameraList = Self.cmioAddress(kCMIOHardwarePropertyDevices)
        CMIOObjectAddPropertyListener(CMIOObjectID(kCMIOObjectSystemObject), &cameraList, privacyCameraListener, nil)
        camerasChanged()
    }

    private func stopCamera() {
        guard cameraStarted else { return }
        cameraStarted = false
        var cameraList = Self.cmioAddress(kCMIOHardwarePropertyDevices)
        CMIOObjectRemovePropertyListener(CMIOObjectID(kCMIOObjectSystemObject), &cameraList, privacyCameraListener, nil)
        for camera in cameras { unwatchCamera(camera) }
        cameras.removeAll()
        cameraActive = false
    }

    // MARK: Microphone

    fileprivate func processesChanged() {
        guard started else { return }
        let current = Set(HAL.objectList(HAL.system, kAudioHardwarePropertyProcessObjectList))
        for gone in processes.subtracting(current) { unwatch(gone) }
        for new in current.subtracting(processes) {
            for selector in watchedSelectors { listen(new, selector, true) }
        }
        processes = current
        evaluateMicrophone()
    }

    private var watchedSelectors: [AudioObjectPropertySelector] {
        outputWatched ? [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput] : [kAudioProcessPropertyIsRunningInput]
    }

    private func listen(_ process: AudioObjectID, _ selector: AudioObjectPropertySelector, _ on: Bool) {
        var address = HAL.address(selector)
        if on {
            AudioObjectAddPropertyListener(process, &address, privacyAudioListener, nil)
        } else {
            AudioObjectRemovePropertyListener(process, &address, privacyAudioListener, nil)
        }
    }

    private func unwatch(_ process: AudioObjectID) {
        for selector in watchedSelectors { listen(process, selector, false) }
    }

    private func setOutputWatched(_ watched: Bool) {
        outputWatched = watched
        for process in processes { listen(process, kAudioProcessPropertyIsRunningOutput, watched) }
        evaluateMicrophone()
    }

    /// Bundle ID and PID are read only for processes that run input or output.
    fileprivate func evaluateMicrophone() {
        guard started else { return }
        var active = false
        var activity: [AudioProcessActivity] = []
        for process in processes {
            let input = (HAL.value(process, kAudioProcessPropertyIsRunningInput, initial: UInt32(0)) ?? 0) != 0
            let output = outputWatched && (HAL.value(process, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) ?? 0) != 0
            guard input || output,
                  let pid = HAL.value(process, kAudioProcessPropertyPID, initial: pid_t(-1)), pid != Self.ownPID else { continue }
            let bundle = HAL.string(process, kAudioProcessPropertyBundleID) ?? ""
            if input, !Self.ignoredBundlePrefixes.contains(where: { bundle.hasPrefix($0) }) { active = true }
            if !bundle.isEmpty { activity.append(AudioProcessActivity(bundleID: bundle, runningInput: input, runningOutput: output)) }
        }
        if active != microphoneActive { microphoneActive = active }
        updateCall(outputWatched ? KeySoundCallDetector.callApp(activity, safariRunning: Self.safariRunning) : nil)
    }

    private static var safariRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty
    }

    /// A browser in its hold gets one timed re-evaluation, since no HAL change may arrive while the call goes on.
    private func updateCall(_ detected: String?) {
        let result = hysteresis.update(detected, at: ProcessInfo.processInfo.systemUptime)
        if result.call != callAppBundleID { callAppBundleID = result.call }
        recheckTask?.cancel(); recheckTask = nil
        guard let due = result.recheckAt else { return }
        let wait = max(0.05, due - ProcessInfo.processInfo.systemUptime + 0.01)
        recheckTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            self?.evaluateMicrophone()
        }
    }

    // MARK: Camera

    private static func cmioAddress(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func cameraDevices() -> [CMIOObjectID] {
        var address = cmioAddress(kCMIOHardwarePropertyDevices)
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &list) == noErr else { return [] }
        return Array(list.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    fileprivate func camerasChanged() {
        guard cameraStarted else { return }
        let current = Set(Self.cameraDevices())
        for gone in cameras.subtracting(current) { unwatchCamera(gone) }
        for new in current.subtracting(cameras) {
            var address = Self.cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
            CMIOObjectAddPropertyListener(new, &address, privacyCameraListener, nil)
        }
        cameras = current
        evaluateCamera()
    }

    private func unwatchCamera(_ camera: CMIOObjectID) {
        var address = Self.cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
        CMIOObjectRemovePropertyListener(camera, &address, privacyCameraListener, nil)
    }

    fileprivate func evaluateCamera() {
        guard cameraStarted else { return }
        let active = cameras.contains { camera in
            var address = Self.cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var running: UInt32 = 0
            var used: UInt32 = 0
            return CMIOObjectGetPropertyData(camera, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &running) == noErr
                && running != 0
        }
        if active != cameraActive { cameraActive = active }
    }

    #if DEBUG
    func galleryFixture(microphone: Bool, camera: Bool, callApp: String? = nil) {
        gallery = true
        microphoneActive = microphone
        cameraActive = camera
        callAppBundleID = callApp
    }
    #endif
}

private func privacyAudioListener(_ object: AudioObjectID, _ count: UInt32, _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
                                  _ context: UnsafeMutableRawPointer?) -> OSStatus {
    var listChanged = false
    for index in 0..<Int(count) where addresses[index].mSelector == kAudioHardwarePropertyProcessObjectList { listChanged = true }
    Task { @MainActor in
        if listChanged { PrivacyIndicators.shared.processesChanged() } else { PrivacyIndicators.shared.evaluateMicrophone() }
    }
    return noErr
}

private func privacyCameraListener(_ object: CMIOObjectID, _ count: UInt32, _ addresses: UnsafePointer<CMIOObjectPropertyAddress>?,
                                   _ context: UnsafeMutableRawPointer?) -> OSStatus {
    var listChanged = false
    if let addresses {
        for index in 0..<Int(count) where addresses[index].mSelector == CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices) {
            listChanged = true
        }
    }
    Task { @MainActor in
        if listChanged { PrivacyIndicators.shared.camerasChanged() } else { PrivacyIndicators.shared.evaluateCamera() }
    }
    return noErr
}
