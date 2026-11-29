import AVFoundation
import SwiftUI

@main
struct VideoFinderApp: App {
    init() {
        // Play sound even when the ring/silent switch is on silent.
        // "Long form video" makes iOS offer TVs and remember the chosen one.
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .moviePlayback, policy: .longFormVideo)
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
