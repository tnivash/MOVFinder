import SwiftUI

/// Pick a TV.
struct TVListView: View {
    @ObservedObject var tv: TVController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(tv.devices) { device in
                        Button {
                            tv.select(device)
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "tv")
                                VStack(alignment: .leading) {
                                    Text(device.name).foregroundStyle(.primary)
                                    Text(device.protocolName).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if tv.selected?.id == device.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    if tv.isScanning {
                        HStack(spacing: 10) { ProgressView(); Text("Searching for TVs…") }
                    } else {
                        Button("Search again") { Task { await tv.scan() } }
                    }
                } footer: {
                    Text("The TV and iPhone must be on the same Wi-Fi. For Apple TV or AirPlay TVs, use the AirPlay icon in the player.")
                }
                if tv.selected != nil {
                    Button("Stop casting", role: .destructive) {
                        tv.stop()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Cast to TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { tv.startDiscovery() }
            .onDisappear { tv.stopDiscovery() }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }
}

/// Remote control for the video on the TV. Empty when not casting.
struct TVRemoteView: View {
    @ObservedObject var tv: TVController
    /// Slider positions while a finger is on them.
    @State private var seeking: Double?
    @State private var loudness: Double?

    var body: some View {
        if let device = tv.selected {
            VStack(spacing: 18) {
                Label("On \(device.name)", systemImage: "tv.fill").font(.headline)
                if let progress = tv.progress {
                    HStack(spacing: 10) { ProgressView(); Text(progress) }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if tv.currentID == nil {
                    Text("Connected. Play a movie to watch it here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if tv.status.state == .failed {
                    Text(tv.error ?? "The TV could not play this video.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                    Button("Try again", systemImage: "arrow.clockwise") { tv.retry() }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                    Button("Play on iPhone instead", systemImage: "iphone") { tv.stop() }
                } else {
                    Text(tv.error ?? tv.status.state.rawValue.capitalized)
                        .font(.footnote)
                        .foregroundStyle(tv.error == nil ? Color.secondary : Color.red)
                    if tv.status.duration > 0 { timeline }
                    transport
                    if tv.isRelaying {
                        Text("Keep MOVFinder open: this video goes through your iPhone.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                    }
                }
                volume
                HStack {
                    sleepMenu
                    Spacer()
                    Button("Stop casting", systemImage: "xmark.circle", role: .destructive) { tv.stop() }
                }
                .font(.subheadline)
            }
            .padding(20)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 22))
        }
    }

    private var timeline: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { seeking ?? min(tv.status.position, tv.status.duration) },
                    set: { seeking = $0 }),
                in: 0...tv.status.duration
            ) { editing in
                if !editing, let target = seeking {
                    tv.seek(to: target)
                    seeking = nil
                }
            }
            .accessibilityLabel("Position")
            HStack {
                Text(clock(seeking ?? tv.status.position))
                Spacer()
                Text(clock(tv.status.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack(spacing: 28) {
            Button("Start again", systemImage: "backward.end.fill") { tv.seek(to: 0) }
            Button("Back 30 seconds", systemImage: "gobackward.30") { tv.skip(by: -30) }
            Button(tv.isPlaying ? "Pause" : "Play",
                   systemImage: tv.isPlaying ? "pause.circle.fill" : "play.circle.fill") { tv.togglePlayPause() }
                .font(.system(size: 54))
            Button("Forward 30 seconds", systemImage: "goforward.30") { tv.skip(by: 30) }
            Button("Forward 10 minutes", systemImage: "forward.fill") { tv.skip(by: 600) }
        }
        .labelStyle(.iconOnly)
        .font(.title2)
        .foregroundStyle(.white)
    }

    @ViewBuilder private var volume: some View {
        if let level = tv.status.volume {
            HStack(spacing: 14) {
                Button(level > 0 ? "Mute" : "Unmute",
                       systemImage: level > 0 ? "speaker.wave.1.fill" : "speaker.slash.fill") { tv.toggleMute() }
                    .labelStyle(.iconOnly)
                    .frame(width: 28)
                Slider(
                    value: Binding(get: { loudness ?? level }, set: { loudness = $0 }),
                    in: 0...1
                ) { editing in
                    if !editing, let target = loudness {
                        tv.setVolume(target)
                        loudness = nil
                    }
                }
                .accessibilityLabel("TV volume")
                Text("\(Int(((loudness ?? level) * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 40, alignment: .trailing)
            }
        } else if tv.currentID != nil && tv.progress == nil {
            Text("This TV has not reported its volume. Use the TV remote.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var sleepMenu: some View {
        Menu {
            Button("Off") { tv.setSleepTimer(minutes: nil) }
            ForEach([15, 30, 60, 90], id: \.self) { minutes in
                Button("Pause in \(minutes) minutes") { tv.setSleepTimer(minutes: minutes) }
            }
        } label: {
            Label(tv.sleepMinutes.map { "Sleep: \($0) min" } ?? "Sleep timer", systemImage: "moon.zzz")
        }
    }

    private func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.isFinite ? seconds : 0).formatted(.time(pattern: .hourMinuteSecond))
    }
}
