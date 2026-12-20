import SwiftUI

struct QueueView: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let current = player.currentTrack {
                    Section("Şimdi Çalıyor") {
                        TrackRow(track: current, isCurrent: true, isPlaying: player.isPlaying)
                    }
                }

                if !player.userQueue.isEmpty {
                    Section("Sıradakiler") {
                        ForEach(Array(player.userQueue.enumerated()), id: \.offset) { entry in
                            TrackRow(track: entry.element, isCurrent: false, isPlaying: false)
                        }
                        .onDelete { offsets in
                            player.removeFromUserQueue(at: offsets)
                        }
                        .onMove { source, destination in
                            player.moveUserQueue(from: source, to: destination)
                        }
                    }
                }

                if player.isShuffled {
                    Section {
                        Text("Karışık çalma açık: sıradaki şarkı rastgele seçilir.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else if !player.upcoming.isEmpty {
                    Section("Listenin Devamı") {
                        ForEach(player.upcoming) { track in
                            Button {
                                player.jump(to: track)
                            } label: {
                                TrackRow(track: track, isCurrent: false, isPlaying: false)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Sıradaki")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Bitti") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
