import Foundation

extension AppStore {
    /// A new track peeks for a moment: artwork, title, artist and play/pause. Not over an open panel,
    /// not with the music module off. A private notch shows only "Playing · <player>".
    func showMusicMoment(_ snapshot: MusicSnapshot) {
        guard document.notch.enabledContents.contains(.music), !NotchVisibility.isAnyPanelOpen else { return }
        let playing = L("notch.musicPlaying")
        let player = music.playerName
        showMoment(NotchMoment(kind: .music, symbol: "music.note", title: snapshot.title, text: snapshot.artist,
                               privateText: player.isEmpty ? playing : playing + " · " + player))
    }
}
