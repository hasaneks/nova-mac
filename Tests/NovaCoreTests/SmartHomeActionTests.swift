import Foundation
import Testing
import NovaCore

private func device(_ native: String, kind: SmartDeviceKind, capabilities: SmartCapabilities,
                    state: SmartDeviceState = SmartDeviceState()) -> SmartDevice {
    SmartDevice(id: SmartDeviceID(provider: .hue, accountID: "bridge", nativeID: native), name: native, kind: kind,
                capabilities: capabilities, state: state)
}

private let lamp = device("lamp", kind: .light, capabilities: [.power, .brightness, .colorTemperature, .color],
                          state: SmartDeviceState(isOn: true, brightness: 60, kelvin: 3000, colorMode: .temperature))
private let fan = device("fan", kind: .fan, capabilities: [.power, .speed, .presets],
                         state: SmartDeviceState(isOn: true, speed: 50, speedStep: 25, presets: ["auto", "sleep"], preset: nil))
private let cover = device("cover", kind: .cover, capabilities: [.openClose, .position],
                           state: SmartDeviceState(position: 0, cover: .closed))
private let lock = device("lock", kind: .lock, capabilities: .lockStateReadOnly, state: SmartDeviceState(lock: .locked))

// MARK: Allow list

@Test func smartActionsFollowCapabilities() {
    #expect(SmartAction.toggle.isAllowed(on: lamp) && SmartAction.brightness(20).isAllowed(on: lamp))
    #expect(SmartAction.kelvin(4000).isAllowed(on: lamp) && SmartAction.color(hue: 10, saturation: 50).isAllowed(on: lamp))
    #expect(!SmartAction.speed(50).isAllowed(on: lamp) && !SmartAction.open.isAllowed(on: lamp))
    #expect(SmartAction.speed(25).isAllowed(on: fan) && SmartAction.preset("sleep").isAllowed(on: fan))
    #expect(!SmartAction.preset("turbo").isAllowed(on: fan) && !SmartAction.preset("").isAllowed(on: fan))
    #expect(!SmartAction.brightness(10).isAllowed(on: fan))
    #expect(SmartAction.toggle.isAllowed(on: cover) && SmartAction.position(40).isAllowed(on: cover))
    #expect(SmartAction.stop.isAllowed(on: cover) && !SmartAction.turnOn.isAllowed(on: cover))
    var offline = lamp
    offline.state.reachable = false
    #expect(!SmartAction.toggle.isAllowed(on: offline))
}

@Test func nothingEverReachesALock() {
    let actions: [SmartAction] = [.toggle, .turnOn, .turnOff, .brightness(50), .kelvin(3000), .color(hue: 0, saturation: 0),
                                  .position(100), .speed(50), .preset("open"), .activate, .stop, .open, .close]
    // Even a lock that claimed every capability takes none of them.
    var claiming = lock
    claiming.capabilities = [.power, .openClose, .activate, .position, .lockStateReadOnly]
    for action in actions {
        #expect(!action.isAllowed(on: lock), "\(action)")
        #expect(!action.isAllowed(on: claiming), "\(action)")
    }
    var queue = SmartActionQueue()
    #expect(queue.submit(.toggle, to: claiming) == .rejected && queue.expected.isEmpty)
}

@Test func smartActionsClampTheirValues() {
    #expect(SmartAction.brightness(140).clamped == .brightness(100) && SmartAction.brightness(-3).clamped == .brightness(0))
    #expect(SmartAction.kelvin(50).clamped == .kelvin(1_000) && SmartAction.kelvin(90_000).clamped == .kelvin(20_000))
    #expect(SmartAction.color(hue: -30, saturation: 130).clamped == .color(hue: 330, saturation: 100))
    #expect(SmartAction.preset(String(repeating: "x", count: 100)).clamped == .preset(String(repeating: "x", count: 64)))
    #expect(SmartAction.toggle.slot == nil && SmartAction.kelvin(1).slot == SmartAction.color(hue: 1, saturation: 1).slot)
    let encoded = try? JSONEncoder().encode([SmartAction.color(hue: 10, saturation: 20), .toggle])
    #expect(encoded.flatMap { try? JSONDecoder().decode([SmartAction].self, from: $0) } == [.color(hue: 10, saturation: 20), .toggle])
}

// MARK: Expected state

@Test func smartDevicesApplyActions() {
    #expect(lamp.applying(.toggle).isActive == false && lamp.applying(.toggle).brightnessPercent == nil)
    #expect(lamp.applying(.brightness(40)).brightnessPercent == 40)
    #expect(lamp.applying(.brightness(0)).isActive == false)
    let colored = lamp.applying(.color(hue: 200, saturation: 80))
    #expect(colored.showsColor && colored.state.hs == SmartHS(hue: 200, saturation: 80))
    #expect(colored.applying(.kelvin(5000)).showsColor == false)
    let preset = fan.applying(.preset("sleep"))
    #expect(preset.state.preset == "sleep" && preset.state.speed == nil && preset.isActive)
    #expect(preset.applying(.speed(75)).state.preset == nil && fan.applying(.speed(0)).isActive == false)
    #expect(cover.applying(.toggle).state.cover == .opening && cover.applying(.toggle).applying(.toggle).state.cover == .open)
    #expect(cover.applying(.position(40)).state.cover == .opening && cover.applying(.close).state.cover == .closing)
    let tv = device("tv", kind: .media, capabilities: [.power, .mediaPlayback], state: SmartDeviceState(isOn: true, playback: .playing))
    #expect(tv.applying(.toggle).isActive == false && tv.applying(.toggle).state.playback == nil)
    let scene = device("scene", kind: .scene, capabilities: .activate)
    #expect(scene.applying(.activate) == scene)
}

@Test func smartDevicesConfirmExpectedStates() {
    let dimmed = lamp.applying(.brightness(40))
    var read = dimmed
    read.state.brightness = 41
    #expect(read.confirms(dimmed))
    read.state.brightness = 50
    #expect(!read.confirms(dimmed))
    let warm = lamp.applying(.kelvin(2700))
    var kelvinRead = warm
    kelvinRead.state.kelvin = 2740
    #expect(kelvinRead.confirms(warm))
    kelvinRead.state.kelvin = 3500
    #expect(!kelvinRead.confirms(warm))
    // A moving cover is confirmed by its destination.
    var opened = cover
    opened.state.cover = .open
    #expect(opened.confirms(cover.applying(.open)))
    #expect(!cover.confirms(cover.applying(.open)))
    // An unavailable read never confirms.
    var gone = lamp.applying(.turnOn)
    gone.state.reachable = false
    #expect(!gone.confirms(lamp.applying(.turnOn)))
    // A media player turned on may come back paused.
    let tv = device("tv", kind: .media, capabilities: .power, state: SmartDeviceState(isOn: false))
    let paused = device("tv", kind: .media, capabilities: .power, state: SmartDeviceState(isOn: true, playback: .paused))
    #expect(paused.confirms(tv.applying(.turnOn)))
    // Fan speeds within half a step count.
    var fanRead = fan.applying(.speed(75))
    fanRead.state.speed = 80
    #expect(fanRead.confirms(fan.applying(.speed(75))))
}

@Test func smartLogicMatchesHomeAssistantForEveryAction() {
    let entities = [HomeAssistantEntity(entityID: "light.a", state: "on", brightness: 128, supportedColorModes: ["color_temp", "hs"],
                                        colorMode: "color_temp", colorTempKelvin: 3000),
                    HomeAssistantEntity(entityID: "light.b", state: "off", supportedColorModes: ["brightness"]),
                    HomeAssistantEntity(entityID: "fan.c", state: "on", percentage: 33, percentageStep: 100.0 / 3,
                                        presetModes: ["auto"], presetMode: "auto", supportedFeatures: 9),
                    HomeAssistantEntity(entityID: "cover.d", state: "closing"),
                    HomeAssistantEntity(entityID: "switch.e", state: "off"),
                    HomeAssistantEntity(entityID: "media_player.f", state: "playing")]
    let actions: [SmartAction] = [.toggle, .turnOn, .turnOff, .brightness(30), .brightness(0), .kelvin(4000),
                                  .color(hue: 120, saturation: 60), .speed(67), .speed(0), .preset("auto"), .open, .close, .stop]
    for entity in entities {
        let device = SmartDevice(homeAssistant: entity, accountID: "ha")
        for action in actions {
            let call = HomeAssistantAction(action, entityID: entity.entityID)
            let haAllows = call.map { $0.isAllowed && entity.isAvailable && entity.supports($0) } ?? false
            #expect(action.isAllowed(on: device) == haAllows, "\(entity.entityID) \(action)")
            guard let call, haAllows else { continue }
            let expected = SmartDevice(homeAssistant: entity.applying(call), accountID: "ha")
            let applied = device.applying(action)
            #expect(applied.isActive == expected.isActive, "\(entity.entityID) \(action)")
            #expect(applied.brightnessPercent == expected.brightnessPercent, "\(entity.entityID) \(action)")
            #expect(applied.speedPercent == expected.speedPercent, "\(entity.entityID) \(action)")
            #expect(applied.state.cover == expected.state.cover, "\(entity.entityID) \(action)")
            #expect(applied.state.preset == expected.state.preset, "\(entity.entityID) \(action)")
        }
    }
}

// MARK: Queue

@Test func smartActionQueueSendsOneCallPerDevice() {
    var queue = SmartActionQueue()
    let now = Date(timeIntervalSince1970: 100)
    #expect(queue.submit(.brightness(30), to: lamp, now: now) == .send(.brightness(30)))
    #expect(queue.isRunning(lamp.id) && queue.shown(lamp.id, now: now)?.brightnessPercent == 30)
    // While it runs, adjustments wait; the newest of a slot replaces the older one.
    let shown = queue.shown(lamp.id, now: now)!
    #expect(queue.submit(.brightness(40), to: shown, now: now) == .queued(.brightness(40)))
    #expect(queue.submit(.kelvin(5000), to: queue.shown(lamp.id, now: now)!, now: now) == .queued(.kelvin(5000)))
    #expect(queue.submit(.brightness(50), to: queue.shown(lamp.id, now: now)!, now: now) == .queued(.brightness(50)))
    #expect(queue.waiting[lamp.id] == [.kelvin(5000), .brightness(50)])
    #expect(queue.isSettling(lamp.id))
    // A waiting toggle goes out as the state it shows; power replaces everything waiting.
    #expect(queue.submit(.toggle, to: queue.shown(lamp.id, now: now)!, now: now) == .queued(.turnOff))
    #expect(queue.waiting[lamp.id] == [.turnOff])
    #expect(queue.finish(lamp.id) == [.turnOff])
    #expect(!queue.isSettling(lamp.id))
    // Activations cannot wait behind a running call.
    let scene = device("scene", kind: .scene, capabilities: .activate)
    #expect(queue.submit(.activate, to: scene, now: now) == .send(.activate))
    #expect(queue.submit(.activate, to: scene, now: now) == .rejected)
}

@Test func smartActionQueueAfterFailures() {
    var queue = SmartActionQueue()
    _ = queue.submit(.brightness(30), to: lamp)
    _ = queue.submit(.brightness(40), to: queue.shown(lamp.id)!)
    // The connection itself failed: nothing waiting goes out and the expected state goes.
    #expect(queue.finish(lamp.id, failure: .unreachable).isEmpty)
    #expect(queue.shown(lamp.id) == nil && !queue.isSettling(lamp.id))
    _ = queue.submit(.brightness(30), to: lamp)
    _ = queue.submit(.brightness(40), to: queue.shown(lamp.id)!)
    // The device answered with an error: the newest waiting value still goes once.
    #expect(queue.finish(lamp.id, failure: .server) == [.brightness(40)])
    #expect(queue.shown(lamp.id)?.brightnessPercent == 40)
    for failure: SmartHomeFailure in [.notFound, .server, .invalidResponse, .rateLimited, .unsupported] {
        #expect(SmartActionQueue.sendsQueued(after: failure))
    }
    for failure: SmartHomeFailure in [.invalidCredentials, .unreachable, .insecureConnection, .untrustedCertificate, .redirect,
                                      .notConfigured, .notLocal, .locked, .pairingTimedOut] {
        #expect(!SmartActionQueue.sendsQueued(after: failure))
    }
}

@Test func smartActionQueueShowsUntilConfirmedOrExpired() {
    var queue = SmartActionQueue()
    let now = Date(timeIntervalSince1970: 100)
    #expect(queue.submit(.turnOff, to: lamp, sending: false, now: now) == .shown(.turnOff))
    #expect(!queue.isRunning(lamp.id) && queue.shown(lamp.id, now: now)?.isActive == false)
    // A read that still disagrees keeps it; one that agrees drops it.
    queue.settle(now: now) { _ in lamp }
    #expect(queue.shown(lamp.id, now: now) != nil)
    queue.settle(now: now) { _ in lamp.applying(.turnOff) }
    #expect(queue.shown(lamp.id, now: now) == nil)
    // It never outlives its lifetime, whatever the reads say.
    _ = queue.submit(.turnOff, to: lamp, sending: false, now: now)
    let later = now.addingTimeInterval(SmartActionQueue.expectationLifetime + 1)
    #expect(queue.shown(lamp.id, now: later) == nil)
    queue.settle(now: later) { _ in lamp }
    #expect(queue.expected.isEmpty)
    // A confirming read-back after the call drops it at once.
    _ = queue.submit(.brightness(30), to: lamp, now: now)
    queue.confirm(lamp.applying(.brightness(31)))
    #expect(queue.expected.isEmpty)
    _ = queue.finish(lamp.id)
    // A removed connection takes its calls along.
    _ = queue.submit(.brightness(30), to: lamp, now: now)
    queue.removeAll(for: lamp.id.account)
    #expect(!queue.isRunning(lamp.id) && queue.expected.isEmpty)
}

@Test func homeAssistantQueueRuleIsTheSmartRule() {
    #expect(HomeAssistantAction.sendsQueued(after: .server) == SmartActionQueue.sendsQueued(after: .server))
    #expect(SmartActionQueue.queue(.speed(40), after: [.brightness(1), .speed(20)]) == [.brightness(1), .speed(40)])
    #expect(SmartActionQueue.queue(.turnOn, after: [.brightness(1)]) == [.turnOn])
    #expect(SmartActionQueue.queue(.open, after: []) == nil)
}

// MARK: Schedule and failures

@Test func smartPollScheduleBacksOffAndYieldsToPush() {
    #expect(SmartPollSchedule.interval(failures: 0) == 10 && SmartPollSchedule.interval(failures: 1) == 20)
    #expect(SmartPollSchedule.interval(failures: 30) == 300)
    #expect(SmartPollSchedule.base(for: [SmartPollSchedule.Surface]()) == nil)
    #expect(SmartPollSchedule.base(for: [.widget, .nativeWidget]) == 30)
    #expect(SmartPollSchedule.base(for: [.nativeWidget]) == 60 && SmartPollSchedule.base(for: [.widget, .notch]) == 10)
    #expect(SmartPollSchedule.pollInterval(pushLive: true, failures: 0, base: 10) == nil)
    #expect(SmartPollSchedule.pollInterval(pushLive: false, failures: 2, base: 30) == 120)
    #expect(SmartPollSchedule.reconnectDelay(attempts: 0) == 0 && SmartPollSchedule.reconnectDelay(attempts: 1) == 10)
    #expect(SmartPollSchedule.reconnectDelay(attempts: 3) == 40 && SmartPollSchedule.reconnectDelay(attempts: 12) == 300)
    #expect(HomeAssistantSchedule.interval(failures: 3, base: 30) == SmartPollSchedule.interval(failures: 3, base: 30))
}

@Test func smartHomeFailuresFromStatusAndTransport() {
    #expect(SmartHomeFailure.status(204) == nil && SmartHomeFailure.status(302) == .redirect)
    #expect(SmartHomeFailure.status(401) == .invalidCredentials && SmartHomeFailure.status(403) == .invalidCredentials)
    #expect(SmartHomeFailure.status(429) == .rateLimited && SmartHomeFailure.status(503) == .server)
    #expect(SmartHomeFailure.status(418) == .invalidResponse)
    #expect(SmartHomeFailure.transport(.serverCertificateUntrusted) == .untrustedCertificate)
    #expect(SmartHomeFailure.transport(.timedOut) == .unreachable)
    #expect(SmartHomeFailure.unreachable.isTransient && !SmartHomeFailure.invalidCredentials.isTransient)
    let original = URLRequest(url: URL(string: "http://192.168.1.2/api/token/abc")!)
    #expect(SmartHomeRedirectPolicy.follow(URLRequest(url: URL(string: "http://evil.example")!), from: original) == nil)
}
