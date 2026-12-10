import Foundation
import Testing
@testable import NovaCore

// Frames as Home Assistant 2024.x sends them (trimmed to the fields Nova reads, plus a few it ignores).

private let token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJhYmMiLCJpYXQiOjE3MDAwMDAwMDB9.c2lnbmF0dXJlLW9mLXRoZS10b2tlbg"
private let account = "192.168.1.20"

private let authRequired = #"{"type":"auth_required","ha_version":"2024.10.1"}"#
private let authOK = #"{"type":"auth_ok","ha_version":"2024.10.1"}"#

private let areas = """
{"id":1,"type":"result","success":true,"result":[
 {"aliases":[],"area_id":"salon","floor_id":null,"icon":null,"labels":[],"name":"Salon","picture":null},
 {"aliases":[],"area_id":"yatak_odasi","floor_id":"ust_kat","icon":"mdi:bed","labels":[],"name":"Yatak Odası","picture":null},
 {"aliases":[],"area_id":"mutfak","name":"Mutfak"}
]}
"""

private let devices = """
{"id":2,"type":"result","success":true,"result":[
 {"area_id":"salon","config_entries":["a1"],"id":"dev_hue_1","manufacturer":"Signify","model":"LCA001","name":"Hue color lamp 1","name_by_user":null},
 {"area_id":"mutfak","id":"dev_shelly","manufacturer":"Shelly","name":"Shelly 2PM"},
 {"area_id":null,"id":"dev_orphan","name":"Loose"}
]}
"""

private let entitiesForDisplay = """
{"id":3,"type":"result","success":true,"result":{"entity_categories":{"0":"config","1":"diagnostic"},"entities":[
 {"ei":"light.salon_lamba","di":"dev_hue_1","pl":"hue","en":"Lamba"},
 {"ei":"cover.mutfak_perde","di":"dev_shelly","ai":"salon","pl":"shelly"},
 {"ei":"switch.orphan","di":"dev_orphan","pl":"demo"},
 {"ei":"input_boolean.misafir","pl":"input_boolean"},
 {"ei":"Bad ID","ai":"salon"}
]}}
"""

private let subscribed = #"{"id":4,"type":"result","success":true,"result":null}"#

private let states = """
{"id":5,"type":"result","success":true,"result":[
 {"entity_id":"light.salon_lamba","state":"on","attributes":{"friendly_name":"Salon Lamba","brightness":128,"supported_color_modes":["color_temp","hs"],"color_mode":"color_temp","color_temp_kelvin":2700},"last_changed":"2024-10-20T08:00:00+00:00","context":{"id":"x"}},
 {"entity_id":"cover.mutfak_perde","state":"open","attributes":{"friendly_name":"Mutfak Perde","current_position":60,"supported_features":15}},
 {"entity_id":"input_boolean.misafir","state":"off","attributes":{"friendly_name":"Misafir Modu","icon":"mdi:account"}},
 {"entity_id":"button.zil","state":"2024-10-19T21:14:03+00:00","attributes":{"friendly_name":"Zil"}},
 {"entity_id":"sensor.not_watched","state":"21.5","attributes":{"unit_of_measurement":"°C"}}
]}
"""

private func stateChanged(_ entity: String, newState: String) -> String {
    """
    {"id":4,"type":"event","event":{"event_type":"state_changed","data":{"entity_id":"\(entity)",\
    "old_state":{"entity_id":"\(entity)","state":"off","attributes":{}},"new_state":\(newState)},\
    "origin":"LOCAL","time_fired":"2024-10-20T08:01:00+00:00","context":{"id":"y"}}}
    """
}

private func json(_ frame: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(frame.utf8))) as? [String: Any] ?? [:]
}

private func id(_ native: String) -> SmartDeviceID { SmartDeviceID(provider: .homeAssistant, accountID: account, nativeID: native) }

private let watched: Set<String> = ["light.salon_lamba", "cover.mutfak_perde", "input_boolean.misafir", "button.zil", "switch.gone"]

/// A session taken through authentication and the registry and state reads.
private func liveSession() -> (HomeAssistantWebSocket, HomeAssistantWebSocket.Output) {
    var session = HomeAssistantWebSocket(token: token, accountID: account, watched: watched)
    _ = session.receive(authRequired)
    _ = session.receive(authOK)
    for frame in [areas, devices, entitiesForDisplay, subscribed] { #expect(session.receive(frame).updates.isEmpty) }
    // Received first: `(session, session.receive(states))` would hand back the copy taken before the snapshot.
    let output = session.receive(states)
    return (session, output)
}

@Test func homeAssistantSocketURLNeverCarriesTheToken() {
    #expect(HomeAssistantWebSocket.url(base: URL(string: "http://192.168.1.20:8123")!)?.absoluteString == "ws://192.168.1.20:8123/api/websocket")
    #expect(HomeAssistantWebSocket.url(base: URL(string: "https://abc.ui.nabu.casa")!)?.absoluteString == "wss://abc.ui.nabu.casa/api/websocket")
    #expect(HomeAssistantWebSocket.url(base: URL(string: "http://[fe80::1%25en0]:8123")!)?.absoluteString == "ws://[fe80::1%25en0]:8123/api/websocket")
    #expect(HomeAssistantWebSocket.url(base: URL(string: "ftp://ha.local")!) == nil)
}

@Test func homeAssistantSocketAuthenticatesThenAsksForRegistriesStatesAndChanges() {
    var session = HomeAssistantWebSocket(token: token, accountID: account, watched: watched)
    #expect(session.phase == .connecting)
    // Nothing but the auth frame goes out before `auth_ok`.
    #expect(session.heartbeat() == .wait)
    let auth = session.receive(authRequired)
    #expect(auth.send.count == 1)
    #expect(json(auth.send[0])["type"] as? String == "auth" && json(auth.send[0])["access_token"] as? String == token)
    #expect(session.phase == .authenticating)

    let ok = session.receive(authOK)
    let sent = ok.send.map(json)
    #expect(sent.map { $0["type"] as? String } == ["config/area_registry/list", "config/device_registry/list",
                                                    "config/entity_registry/list_for_display", "subscribe_events", "get_states"])
    #expect(sent.map { $0["id"] as? Int } == [1, 2, 3, 4, 5])
    #expect(sent[3]["event_type"] as? String == "state_changed")
    // The token is in the auth frame only.
    #expect(!ok.send.contains { $0.contains(token) })
    #expect(session.phase == .syncing && ok.updates.isEmpty)
}

@Test func homeAssistantSocketSnapshotPlacesEntitiesInTheirRooms() throws {
    let (session, output) = liveSession()
    #expect(session.phase == .live)
    #expect(output.updates.first == .connected)
    guard case .snapshot(let list)? = output.updates.dropFirst().first else {
        Issue.record("No snapshot")
        return
    }
    let byID = Dictionary(uniqueKeysWithValues: list.map { ($0.id.nativeID, $0) })
    #expect(Set(byID.keys) == ["light.salon_lamba", "cover.mutfak_perde", "input_boolean.misafir", "button.zil"])
    // The device's area, the entity's own area over its device's, none without one.
    #expect(byID["light.salon_lamba"]?.room == "Salon")
    #expect(byID["cover.mutfak_perde"]?.room == "Salon")
    #expect(byID["input_boolean.misafir"]?.room == nil)
    let light = try #require(byID["light.salon_lamba"])
    #expect(light.isActive && light.brightnessPercent == 50 && light.state.kelvin == 2700)
    let cover = try #require(byID["cover.mutfak_perde"])
    #expect(cover.capabilities.contains(.position) && cover.state.position == 60)
    let helper = try #require(byID["input_boolean.misafir"])
    #expect(helper.kind == .switch && helper.capabilities == .power && !helper.isActive)
    let button = try #require(byID["button.zil"])
    #expect(button.primaryAction == .activate && button.capabilities == .activate && button.symbol == "button.programmable")
    // A watched entity Home Assistant does not have reads as gone.
    #expect(output.updates.last == .removed(id("switch.gone")))
    #expect(session.registry.room(for: "light.salon_lamba") == "Salon")
}

@Test func homeAssistantSocketPassesOnWatchedChangesOnly() {
    var (session, _) = liveSession()
    let off = session.receive(stateChanged("light.salon_lamba", newState: #"{"entity_id":"light.salon_lamba","state":"off","attributes":{"friendly_name":"Salon Lamba"}}"#))
    guard case .changed(let light)? = off.updates.first else {
        Issue.record("No change")
        return
    }
    #expect(off.updates.count == 1 && light.id == id("light.salon_lamba") && !light.isActive && light.room == "Salon")
    // Another entity's change costs nothing.
    #expect(session.receive(stateChanged("sensor.not_watched", newState: #"{"entity_id":"sensor.not_watched","state":"22"}"#)).updates.isEmpty)
    // Deleted: its new state is null.
    #expect(session.receive(stateChanged("button.zil", newState: "null")).updates == [.removed(id("button.zil"))])
    // Other events and junk are ignored.
    #expect(session.receive(#"{"id":4,"type":"event","event":{"event_type":"call_service","data":{}}}"#).updates.isEmpty)
    #expect(session.receive("not json").updates.isEmpty)
}

@Test func homeAssistantSocketReadsCoalescedFramesAndEarlyChanges() {
    var session = HomeAssistantWebSocket(token: token, accountID: account, watched: ["input_boolean.misafir"])
    _ = session.receive(authRequired)
    _ = session.receive(authOK)
    // A change before the snapshot is not sent on its own; `get_states`, answered after the subscription, is newer.
    let early = stateChanged("input_boolean.misafir", newState: #"{"entity_id":"input_boolean.misafir","state":"on","attributes":{}}"#)
    #expect(session.receive(early).updates.isEmpty)
    let batch = "[" + [areas, devices, entitiesForDisplay, subscribed].joined(separator: ",") + "]"
    #expect(session.receive(batch).updates.isEmpty)
    let output = session.receive("[" + states + "]")
    #expect(output.updates.first == .connected)
    guard case .snapshot(let list)? = output.updates.last else {
        Issue.record("No snapshot")
        return
    }
    #expect(list.count == 1 && list.first?.isActive == false)
    // Changes after the snapshot go out.
    #expect(session.receive(early).updates.count == 1)
}

@Test func homeAssistantSocketFallsBackToTheFullEntityRegistry() {
    var session = HomeAssistantWebSocket(token: token, accountID: account, watched: ["light.salon_lamba"])
    _ = session.receive(authRequired)
    _ = session.receive(authOK)
    _ = session.receive(areas)
    _ = session.receive(devices)
    let fallback = session.receive(#"{"id":3,"type":"result","success":false,"error":{"code":"unknown_command","message":"Unknown command."}}"#)
    #expect(fallback.send.map { json($0)["type"] as? String } == ["config/entity_registry/list"])
    let nextID = json(fallback.send[0])["id"] as? Int ?? 0
    _ = session.receive(subscribed)
    // The states alone are not enough: the snapshot waits for the registry.
    #expect(session.receive(states).updates.isEmpty)
    let full = """
    {"id":\(nextID),"type":"result","success":true,"result":[
     {"area_id":"yatak_odasi","device_id":"dev_hue_1","entity_id":"light.salon_lamba","platform":"hue","name":null}
    ]}
    """
    let output = session.receive(full)
    guard case .snapshot(let list)? = output.updates.last else {
        Issue.record("No snapshot")
        return
    }
    #expect(list.first?.room == "Yatak Odası")
}

@Test func homeAssistantSocketGoesOnWithoutRegistries() {
    // A user without admin rights may be refused the registries; tiles still come, without rooms.
    var session = HomeAssistantWebSocket(token: token, accountID: account, watched: ["light.salon_lamba"])
    _ = session.receive(authRequired)
    _ = session.receive(authOK)
    let refused = #"{"type":"result","success":false,"error":{"code":"unauthorized","message":"Unauthorized"},"id":"#
    _ = session.receive(refused + "1}")
    _ = session.receive(refused + "2}")
    let fallback = session.receive(refused + "3}")
    _ = session.receive(refused + "\(json(fallback.send[0])["id"] as? Int ?? 0)}")
    _ = session.receive(subscribed)
    let output = session.receive(states)
    #expect(output.updates.first == .connected)
    guard case .snapshot(let list)? = output.updates.last else {
        Issue.record("No snapshot")
        return
    }
    #expect(list.count == 1 && list.first?.room == nil)
}

@Test func homeAssistantSocketEndsOnARefusedToken() {
    var session = HomeAssistantWebSocket(token: token, accountID: account, watched: watched)
    _ = session.receive(authRequired)
    let output = session.receive(#"{"type":"auth_invalid","message":"Invalid access token or password"}"#)
    #expect(output.failure == .invalidCredentials && session.phase == .closed)
    #expect(session.receive(authOK).send.isEmpty)
    #expect(session.heartbeat() == .dead)

    var refused = HomeAssistantWebSocket(token: token, accountID: account, watched: watched)
    _ = refused.receive(authRequired)
    _ = refused.receive(authOK)
    let subscription = refused.receive(#"{"id":4,"type":"result","success":false,"error":{"code":"unauthorized","message":"Unauthorized"}}"#)
    #expect(subscription.failure == .invalidCredentials)

    var invalid = HomeAssistantWebSocket(token: "short", accountID: account, watched: watched)
    #expect(invalid.receive(authRequired).failure == .notConfigured)
}

@Test func homeAssistantSocketHeartbeatNeedsAPong() {
    var (session, _) = liveSession()
    guard case .send(let ping) = session.heartbeat() else {
        Issue.record("No ping")
        return
    }
    let pingID = json(ping)["id"] as? Int ?? 0
    #expect(json(ping)["type"] as? String == "ping" && pingID > 5)
    _ = session.receive(#"{"id":\#(pingID),"type":"pong"}"#)
    guard case .send(let next) = session.heartbeat() else {
        Issue.record("No second ping")
        return
    }
    #expect((json(next)["id"] as? Int ?? 0) > pingID)
    // No pong for the second ping: dead at the next beat.
    #expect(session.heartbeat() == .dead)

    var stuck = HomeAssistantWebSocket(token: token, accountID: account, watched: watched)
    _ = stuck.receive(authRequired)
    #expect(stuck.heartbeat() == .wait)
    #expect(stuck.heartbeat() == .dead)
}

@Test func homeAssistantRegistryResolvesRoomsLeniently() {
    let registry = HomeAssistantRegistry(
        areas: HomeAssistantRegistry.areas(from: [["area_id": "salon", "name": "  Salon\n"], ["area_id": 3, "name": "x"], "junk"]),
        deviceAreas: HomeAssistantRegistry.deviceAreas(from: [["id": "d1", "area_id": "salon"], ["id": "d2", "area_id": NSNull()]]),
        entities: HomeAssistantRegistry.entities(from: [["entity_id": "light.a", "device_id": "d1"],
                                                        ["entity_id": "light.b", "device_id": "d2"],
                                                        ["entity_id": "light.c", "area_id": "missing"]]))
    #expect(registry.room(for: "light.a") == "Salon")
    #expect(registry.room(for: "light.b") == nil && registry.room(for: "light.c") == nil && registry.room(for: "light.z") == nil)
    #expect(registry.hasRooms && !HomeAssistantRegistry().hasRooms)
    #expect(HomeAssistantRegistry.areas(from: nil).isEmpty && HomeAssistantRegistry.entities(from: "x").isEmpty)
}
