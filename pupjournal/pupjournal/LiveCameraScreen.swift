import AVFoundation
import SwiftUI
import UIKit

/// Shows the live camera with a skeleton drawn on every dog in view.
struct LiveCameraScreen: View {
    @State private var camera = LiveCameraModel()
    @Environment(\.openURL) private var openURL

    var body: some View {
        content
            .navigationTitle("Live camera")
            .navigationBarTitleDisplayMode(.inline)
            .task { await camera.run() }
            .onDisappear { camera.stop() }
    }

    @ViewBuilder private var content: some View {
        switch camera.state {
        case .starting:
            ProgressView("Starting camera…")
        case .running:
            VStack(spacing: 12) {
                CameraPreview(session: camera.session)
                    .overlay { SkeletonOverlay(dogs: camera.dogs, videoSize: camera.frameSize) }
                    .clipShape(.rect(cornerRadius: 12))
                Text(camera.dogs.isEmpty ? "Point the camera at your dog" : dogsInViewText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                BodyPartLegend()
            }
            .padding()
        case .denied:
            ContentUnavailableView {
                Label("Camera access is off", systemImage: "camera")
            } description: {
                Text("Pup Journal needs the camera to watch your dog. You can turn it on in Settings.")
            } actions: {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                .buttonStyle(.borderedProminent)
            }
        case .unavailable:
            ContentUnavailableView(
                "No camera available", systemImage: "camera",
                description: Text("This device has no camera. Try Pup Journal on an iPhone."))
        case .failed(let message):
            ContentUnavailableView(
                "The camera stopped", systemImage: "exclamationmark.triangle", description: Text(message))
        }
    }

    private var dogsInViewText: String {
        camera.dogs.count == 1 ? "1 dog in view" : "\(camera.dogs.count) dogs in view"
    }
}

/// The camera picture, scaled to fit without cropping so skeletons line up with it.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        // Safe: layerClass above makes this view's layer a preview layer.
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        if let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}
