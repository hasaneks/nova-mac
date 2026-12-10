import Testing
import NovaCore

@MainActor private final class FakeSystem {
    var state: PermissionState
    var requests = 0
    var settingsOpened = 0
    var sleeps = 0
    /// State reported after this many polls.
    var grantAfterPolls: Int?
    var afterRequest: PermissionState?

    init(_ state: PermissionState) { self.state = state }

    func flow(_ kind: PermissionKind) -> PermissionPrimerFlow {
        PermissionPrimerFlow(kind: kind, actions: .init(
            state: { self.state },
            request: { self.requests += 1; if let next = self.afterRequest { self.state = next } },
            openSettings: { self.settingsOpened += 1 },
            sleep: { _ in
                self.sleeps += 1
                if let after = self.grantAfterPolls, self.sleeps >= after { self.state = .granted }
            }))
    }
}

@MainActor struct PermissionPrimerFlowTests {
    @Test func grantedFinishesWithoutUI() async {
        let system = FakeSystem(.granted)
        let flow = system.flow(.calendar)
        await flow.start()
        #expect(flow.phase == .finished(true))
        #expect(system.requests == 0)
    }

    @Test func laterNeverCallsTheSystemRequest() async {
        let system = FakeSystem(.notDetermined)
        let flow = system.flow(.notifications)
        await flow.start()
        #expect(flow.phase == .asking(.prime))
        flow.later()
        await flow.allow()
        #expect(flow.phase == .finished(false))
        #expect(system.requests == 0)
        #expect(system.settingsOpened == 0)
    }

    @Test func allowAsksOnceAndReportsTheAnswer() async {
        let system = FakeSystem(.notDetermined)
        system.afterRequest = .granted
        let flow = system.flow(.camera)
        await flow.start()
        await flow.allow()
        #expect(flow.phase == .finished(true))
        #expect(system.requests == 1)

        let refused = FakeSystem(.notDetermined)
        refused.afterRequest = .denied
        let second = refused.flow(.camera)
        await second.start()
        await second.allow()
        #expect(second.phase == .finished(false))
        #expect(refused.sleeps == 0)
    }

    @Test func deniedOpensSettingsInsteadOfAPrompt() async {
        let system = FakeSystem(.denied)
        system.grantAfterPolls = 3
        let flow = system.flow(.calendar)
        await flow.start()
        #expect(flow.phase == .asking(.openSettings))
        await flow.allow()
        #expect(system.requests == 0)
        #expect(system.settingsOpened == 1)
        #expect(flow.phase == .finished(true))
        #expect(system.sleeps == 3)
    }

    @Test func settingsGrantIsWatchedUntilItArrives() async {
        let system = FakeSystem(.notDetermined)
        system.grantAfterPolls = 5
        let flow = system.flow(.accessibility)
        await flow.start()
        await flow.allow()
        #expect(system.requests == 1)
        #expect(flow.phase == .finished(true))
        #expect(system.sleeps == 5)
    }

    @Test func watchingStopsAfterTheLimit() async {
        let system = FakeSystem(.notDetermined)
        let flow = system.flow(.inputMonitoring)
        await flow.start()
        await flow.allow()
        #expect(flow.phase == .finished(false))
        #expect(system.sleeps == PermissionPrimerFlow.pollLimit)
    }

    @Test func automationFinishesAfterAsking() async {
        let system = FakeSystem(.notDetermined)
        let flow = system.flow(.automation)
        await flow.start()
        await flow.allow()
        #expect(flow.phase == .finished(true))
        #expect(system.requests == 1)
        #expect(!PermissionKind.automation.statusIsKnown)
    }

    @Test func remindersIsNotOfferedUntilSyncExists() {
        #expect(!PermissionKind.offered.contains(.reminders))
        #expect(PermissionKind.offered.count == PermissionKind.allCases.count - 1)
        #expect(PermissionKind(rawValue: "reminders") == .reminders)
    }
}
