import MusicKit
import SwiftUI
import UIKit

struct WorkoutMusicToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            WorkoutMusicButton()
        }
    }
}

private struct WorkoutMusicButton: View {
    @State private var showsMusic = false

    var body: some View {
        Button {
            showsMusic = true
        } label: {
            Image(systemName: "music.note")
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Music")
        .accessibilityIdentifier("workout.music")
        .sheet(isPresented: $showsMusic) {
            WorkoutMusicView()
        }
    }
}

private struct WorkoutMusicView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("workoutMusicSpotifyPlaylistURL") private var savedSpotifyLink = ""
    @State private var spotifyLink = ""
    @State private var spotifyError = false
    @State private var authorization = MusicAuthorization.Status.notDetermined
    @State private var isRequestingAuthorization = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Apple Music") {
                    switch authorization {
                    case .authorized:
                        WorkoutAppleMusicView()
                    case .notDetermined:
                        Button("Connect Apple Music", action: connectAppleMusic)
                            .disabled(isRequestingAuthorization)
                            .accessibilityIdentifier("workout.music.apple.connect")
                    case .denied:
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("Allow Apple Music in Settings", destination: url)
                        }
                    case .restricted:
                        Text("Apple Music access is restricted on this device.")
                            .foregroundStyle(Color.fwbMuted)
                    @unknown default:
                        Text("Apple Music is unavailable.")
                            .foregroundStyle(Color.fwbMuted)
                    }
                }

                Section {
                    if let playlist = WorkoutMusicLink.spotifyPlaylist(savedSpotifyLink) {
                        Link(destination: playlist) {
                            Label("Open Playlist in Spotify", systemImage: "arrow.up.right")
                        }
                        .accessibilityIdentifier("workout.music.spotify.open")
                    } else if let spotify = URL(string: "https://open.spotify.com/") {
                        Link(destination: spotify) {
                            Label("Open Spotify", systemImage: "arrow.up.right")
                        }
                    }
                    TextField("Spotify playlist link", text: $spotifyLink)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: spotifyLink) { _, _ in spotifyError = false }
                        .accessibilityIdentifier("workout.music.spotify.link")
                    if spotifyError {
                        Text("Copy a playlist link from Spotify and paste it here.")
                            .foregroundStyle(Color.fwbRed)
                            .accessibilityIdentifier("workout.music.spotify.error")
                    }
                    Button("Save Playlist Link", action: saveSpotifyPlaylist)
                        .disabled(spotifyLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("workout.music.spotify.save")
                    if !savedSpotifyLink.isEmpty {
                        Button("Remove Saved Link", role: .destructive) {
                            savedSpotifyLink = ""
                            spotifyLink = ""
                        }
                        .accessibilityIdentifier("workout.music.spotify.remove")
                    }
                } header: {
                    Text("Spotify")
                } footer: {
                    Text("Open your playlist in Spotify, then return to GRUNTR for your workout.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbBackground.ignoresSafeArea())
            .tint(Color.fwbLime)
            .navigationTitle("Workout Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                authorization = MusicAuthorization.currentStatus
                spotifyLink = savedSpotifyLink
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { authorization = MusicAuthorization.currentStatus }
            }
        }
    }

    private func connectAppleMusic() {
        isRequestingAuthorization = true
        Task {
            authorization = await MusicAuthorization.request()
            isRequestingAuthorization = false
        }
    }

    private func saveSpotifyPlaylist() {
        guard let url = WorkoutMusicLink.spotifyPlaylist(spotifyLink) else {
            spotifyError = true
            return
        }
        savedSpotifyLink = url.absoluteString
        spotifyLink = url.absoluteString
    }
}

private struct WorkoutAppleMusicView: View {
    private let player = SystemMusicPlayer.shared
    @State private var queue = SystemMusicPlayer.shared.queue
    @State private var playlists: [Playlist] = []
    @State private var loadedBatch: MusicItemCollection<Playlist>?
    @State private var isLoading = true
    @State private var libraryUnavailable = false
    @State private var isChangingPlayback = false
    @State private var playbackError: String?

    var body: some View {
        WorkoutAppleMusicPlayback(
            state: player.state, queue: queue, isBusy: isChangingPlayback, changePlayback: changePlayback
        )
        if let playbackError {
            Text(playbackError).foregroundStyle(Color.fwbRed)
        }

        Text("Your playlists")
            .font(FWBFont.footnote.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .task {
                if loadedBatch == nil && playlists.isEmpty { await loadPlaylists() }
            }

        ForEach(playlists) { playlist in
            Button {
                changePlayback {
                    player.queue = MusicPlayer.Queue(for: [playlist])
                    queue = player.queue
                    try await player.play()
                }
            } label: {
                Label(playlist.name, systemImage: "play.circle")
            }
            .disabled(isChangingPlayback)
        }

        libraryStatus
    }

    private var libraryStatus: some View {
        Group {
            if isLoading {
                ProgressView("Loading playlists")
            } else if libraryUnavailable {
                Button("Retry Loading Playlists") { Task { await loadPlaylists() } }
                Text("Your Apple Music playlists couldn’t be loaded.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            } else if playlists.isEmpty {
                Text("Playlists you add in Apple Music appear here.")
                    .foregroundStyle(Color.fwbMuted)
            } else if loadedBatch?.hasNextBatch == true {
                Button("Load More Playlists") { Task { await loadPlaylists() } }
            }
        }
    }

    private func changePlayback(_ action: @escaping @MainActor () async throws -> Void) {
        guard !isChangingPlayback else { return }
        isChangingPlayback = true
        playbackError = nil
        Task {
            defer { isChangingPlayback = false }
            do {
                try await action()
            } catch {
                playbackError = "Apple Music couldn’t complete that action. Check playback in the Music app."
            }
        }
    }

    private func loadPlaylists() async {
        isLoading = true
        libraryUnavailable = false
        defer { isLoading = false }
        do {
            let batch: MusicItemCollection<Playlist>?
            if let loadedBatch {
                batch = try await loadedBatch.nextBatch(limit: 30)
            } else {
                var request = MusicLibraryRequest<Playlist>()
                request.limit = 30
                request.sort(by: \.name, ascending: true)
                batch = try await request.response().items
            }
            try Task.checkCancellation()
            loadedBatch = batch
            if let batch { playlists.append(contentsOf: batch) }
        } catch is CancellationError {
            return
        } catch {
            libraryUnavailable = true
        }
    }
}

private struct WorkoutAppleMusicPlayback: View {
    @ObservedObject var state: MusicPlayer.State
    @ObservedObject var queue: MusicPlayer.Queue
    let isBusy: Bool
    let changePlayback: (@escaping @MainActor () async throws -> Void) -> Void
    private let player = SystemMusicPlayer.shared

    var body: some View {
        if let track = queue.currentEntry {
            VStack(alignment: .leading, spacing: 8) {
                Text(track.title).font(FWBFont.headline)
                if let subtitle = track.subtitle {
                    Text(subtitle).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                HStack(spacing: 12) {
                    playbackButton("Previous track", icon: "backward.fill") {
                        try await player.skipToPreviousEntry()
                    }
                    if state.playbackStatus == .playing {
                        playbackButton("Pause", icon: "pause.fill") { player.pause() }
                    } else {
                        playbackButton("Play", icon: "play.fill") { try await player.play() }
                    }
                    playbackButton("Next track", icon: "forward.fill") {
                        try await player.skipToNextEntry()
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isBusy)
            }
        }
    }

    private func playbackButton(
        _ title: String, icon: String, action: @escaping @MainActor () async throws -> Void
    ) -> some View {
        Button {
            changePlayback(action)
        } label: {
            Image(systemName: icon)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(title)
    }
}

enum WorkoutMusicLink {
    static func spotifyPlaylist(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text) else { return nil }

        let identifier: Substring
        if parts.scheme?.lowercased() == "spotify" {
            let fields = text.split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count == 3, fields[1] == "playlist" else { return nil }
            identifier = fields[2]
        } else {
            guard parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "open.spotify.com",
                  parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
            let path = parts.percentEncodedPath.split(separator: "/")
            let playlistPath = path.count == 3 && path[0].hasPrefix("intl-") ? path.dropFirst() : path[...]
            guard playlistPath.count == 2, playlistPath.first == "playlist", let last = playlistPath.last else { return nil }
            identifier = last
        }
        guard identifier.utf8.count == 22, identifier.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }) else { return nil }
        return URL(string: "https://open.spotify.com/playlist/\(identifier)")
    }
}
