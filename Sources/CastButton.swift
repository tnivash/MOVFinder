import AVKit
import SwiftUI

/// Apple's AirPlay picker: sends the video to an Apple TV or AirPlay TV.
struct CastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true  // lists TVs first
        picker.tintColor = .systemBlue
        picker.activeTintColor = .systemGreen
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
