import AVFoundation
import SwiftData
import SwiftUI
import UIKit

/// The live camera with a skeleton on every dog in view, where training happens: listen for
/// spoken commands and count reps from the command table.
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
            CameraTrainingView(camera: camera)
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
}

/// The running camera with training controls: the "Waiting for…" banner on the picture,
/// and the command table and Listen button below it.
struct CameraTrainingView: View {
    let camera: LiveCameraModel
    @Query(sort: \TrainingCommand.sortOrder) private var commands: [TrainingCommand]
    @AppStorage("dogName") private var dogName = ""
    @State private var session = TrainingSessionModel()
    @State private var listener = CommandListener()
    @State private var isEditingCommands = false
    @State private var notice: String?
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        VStack(spacing: 10) {
            CameraPreview(session: camera.session)
                .overlay { SkeletonOverlay(dogs: camera.dogs, videoSize: camera.frameSize, pictureFillsBox: true) }
                .overlay { RepCountedCheck(repCount: session.reps.count) }
                .overlay(alignment: .top) {
                    AwaitedCommandBanner(session: session, dogName: dogName).padding(8)
                }
                .overlay(alignment: .center) {
                    if let notice { BannerLabel(text: notice, systemImage: "checkmark.circle") }
                }
                .overlay(alignment: .bottom) {
                    Text(cameraStatusText)
                        .font(.caption.weight(camera.posture == nil ? .regular : .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(8)
                }
                // The picture fills all the space above the command table, edge to edge, so it
                // is as big as it can be. The top and bottom of what the camera sees are cropped.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: 24))
            CommandTable(commands: commands, session: session) { commandName in
                if let rep = session.markRepFromTap(for: commandName) {
                    RepRecord.save(rep, on: .now, source: .tapped, in: modelContext)
                } else {
                    showNotice("The camera already counted that \(commandName).")
                }
            } onRemove: { commandName in
                if let rep = session.removeLastRep(for: commandName) {
                    RepRecord.delete(repID: rep.id, in: modelContext)
                }
            }
            .frame(height: 220)
            ListenButton(listener: listener) {
                Task { await startListening() }
            } onStop: {
                listener.stop()
                session.cancelAwaited()
            }
        }
        .padding()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit commands", systemImage: "list.bullet") { isEditingCommands = true }
            }
        }
        .sheet(isPresented: $isEditingCommands) { CommandEditorScreen() }
        .onChange(of: isEditingCommands) { _, isEditing in
            // Restart listening after editing so new words are heard.
            if !isEditing && listener.isOn {
                listener.stop()
                Task { await startListening() }
            }
        }
        .task(id: session.awaited) {
            // End the wait when the dog's time is up.
            guard let secondsLeft = session.secondsLeftForAwaited else { return }
            try? await Task.sleep(for: .seconds(secondsLeft))
            session.expireAwaitedIfTimeIsUp()
        }
        .onChange(of: camera.posture) { _, posture in session.dogPostureChanged(to: posture) }
        .task(id: session.awaited?.postureSeenSince) {
            // Once the dog has held the position for a full second, the camera counts the rep.
            guard session.awaited?.postureSeenSince != nil else { return }
            try? await Task.sleep(for: .seconds(TrainingSessionModel.secondsToHold))
            if let rep = session.countIfHeld(currentPosture: camera.posture) {
                RepRecord.save(rep, on: .now, source: .camera, in: modelContext)
            }
        }
        .onDisappear { listener.stop() }
    }

    /// Shows a short message on the camera picture, then removes it.
    private func showNotice(_ message: String) {
        notice = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if notice == message { notice = nil }
        }
    }

    private var cameraStatusText: String {
        if camera.dogs.isEmpty { return "Point the camera at your dog" }
        if let tilt = camera.tiltDown, !CameraAngle.canReadPosture(tiltDown: tilt) {
            return "Phone tilted \(Int(tilt.rounded()))° down. Hold it level with your dog to see positions."
        }
        if let posture = camera.posture { return posture.label }
        return "Can't tell your dog's position. Film from the side."
    }

    private func startListening() async {
        await listener.start(commands: commands.map(\.spokenCommand)) { commandName in
            let expected = commands.first { $0.name == commandName }?.detectableAction.posture
            session.heard(commandName, expectedPosture: expected, currentPosture: camera.posture)
        }
    }
}

/// The camera picture, scaled to fill its box with the edges cropped off. `SkeletonOverlay`
/// with `pictureFillsBox` lines the skeletons up with it.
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
        view.previewLayer.videoGravity = .resizeAspectFill
        if let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}
