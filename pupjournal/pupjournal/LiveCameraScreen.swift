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
    @State private var notice: CameraNotice?
    @State private var previewSize = CGSize.zero
    @State private var isShowingOffScreenWarning = false
    @State private var isSavingRecording = false
    /// Shown instead of "Tap your dog" when a tap while choosing a dog missed every dog.
    @State private var chooseDogHint: String?
    @Environment(\.modelContext) private var modelContext

    /// Warn once this share of the main dog's points is cropped off the picture (Edward's choice).
    static let shareOffScreenForWarning = 0.5
    /// How long the dog must stay mostly off (or back on) screen before the warning changes,
    /// so it doesn't flicker as a paw crosses the edge.
    static let secondsBeforeWarningChanges = 0.5

    /// True while at least half of the main dog's points land outside the visible picture.
    /// The camera still sees those points; they are only cropped from the screen.
    private var isMainDogMostlyOffScreen: Bool {
        guard let mainDog = camera.mainDog, previewSize != .zero else { return false }
        let share = SkeletonOverlay.shareOffScreen(
            of: mainDog, videoSize: camera.frameSize, box: CGRect(origin: .zero, size: previewSize))
        return share >= Self.shareOffScreenForWarning
    }

    var body: some View {
        VStack(spacing: 10) {
            CameraPreview(session: camera.session)
                .overlay { skeletonLayer }
                .overlay { RepCountedCheck(repCount: session.reps.count) }
                .overlay(alignment: .top) {
                    AwaitedCommandBanner(session: session, dogName: dogName).padding(8)
                }
                .overlay(alignment: .center) {
                    if let notice, !camera.isChoosingDog {
                        BannerLabel(text: notice.text, systemImage: notice.systemImage)
                    }
                }
                .overlay(alignment: .bottom) {
                    VStack(alignment: .trailing, spacing: 8) {
                        chooseDogButton
                        cameraStatus
                    }
                    .padding(8)
                }
                // The picture fills all the space above the command table, edge to edge, so it
                // is as big as it can be. The top and bottom of what the camera sees are cropped.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { previewSize = $0 }
                .clipShape(.rect(cornerRadius: 24))
                .overlay {
                    // A red frame around the picture while recording.
                    if camera.isRecording { RoundedRectangle(cornerRadius: 24).stroke(.red, lineWidth: 4) }
                }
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
            HStack(alignment: .top, spacing: 10) {
                ListenButton(listener: listener) {
                    Task { await startListening() }
                } onStop: {
                    listener.stop()
                    session.cancelAwaited()
                }
                RecordButton(startedAt: camera.recordingStartedAt, isSaving: isSavingRecording) {
                    Task { camera.isRecording ? await finishRecording() : await startRecording() }
                }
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
        .task(id: isMainDogMostlyOffScreen) {
            // Each change restarts this wait, so the warning only changes once it has held.
            let isMostlyOff = isMainDogMostlyOffScreen
            try? await Task.sleep(for: .seconds(Self.secondsBeforeWarningChanges))
            if !Task.isCancelled { isShowingOffScreenWarning = isMostlyOff }
        }
        .task(id: session.awaited?.postureSeenSince) {
            // Once the dog has held the position for `secondsToHold`, the camera counts the rep.
            guard session.awaited?.postureSeenSince != nil else { return }
            try? await Task.sleep(for: .seconds(TrainingSessionModel.secondsToHold))
            if let rep = session.countIfHeld(currentPosture: camera.posture) {
                RepRecord.save(rep, on: .now, source: .camera, in: modelContext)
            }
        }
        .onDisappear {
            listener.stop()
            // Leaving the camera ends the recording; save what was filmed.
            if camera.isRecording { Task { await finishRecording() } }
        }
    }

    // MARK: - Following one dog

    /// Every dog while none is chosen, otherwise only the chosen one, faded while it is
    /// briefly missed. While choosing, a still picture covers the live one and a tap picks a dog.
    @ViewBuilder private var skeletonLayer: some View {
        if camera.isChoosingDog {
            if let frozen = camera.frozenFrame {
                GeometryReader { geometry in
                    ZStack {
                        // Scaled to fill and centered, like the live preview, so skeletons line up.
                        Image(decorative: frozen.picture, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                        SkeletonOverlay(dogs: frozen.dogs, videoSize: frozen.size, pictureFillsBox: true)
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { location in
                                chooseDog(at: location, in: geometry.size, frameSize: frozen.size)
                            }
                    }
                }
            }
        } else {
            switch camera.chosenDog {
            case nil:
                SkeletonOverlay(dogs: camera.dogs, videoSize: camera.frameSize, pictureFillsBox: true)
            case .found(let pose):
                SkeletonOverlay(dogs: [pose], videoSize: camera.frameSize, pictureFillsBox: true)
            case .holding(let pose):
                SkeletonOverlay(dogs: [pose], videoSize: camera.frameSize, pictureFillsBox: true).opacity(0.4)
            case .lost:
                EmptyView()
            }
        }
    }

    private var chooseDogButton: some View {
        Group {
            if camera.isChoosingDog {
                Button("Cancel") {
                    camera.cancelChoosingDog()
                    chooseDogHint = nil
                }
            } else {
                Button("My dog", systemImage: "pawprint") {
                    chooseDogHint = nil
                    camera.startChoosingDog()
                }
                .accessibilityLabel(camera.chosenDog == nil ? "Choose my dog" : "Choose a different dog")
            }
        }
        .font(.caption.weight(.semibold))
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .background(.ultraThinMaterial, in: .capsule)
    }

    private func chooseDog(at location: CGPoint, in size: CGSize, frameSize: CGSize) {
        let videoRect = SkeletonOverlay.fillRect(for: frameSize, in: CGRect(origin: .zero, size: size))
        if camera.chooseDog(at: SkeletonOverlay.videoPoint(location, in: videoRect)) {
            chooseDogHint = nil
        } else {
            chooseDogHint = camera.frozenFrame?.dogs.isEmpty ?? true
                ? "No dog found in this picture. Tap Cancel and try again."
                : "Tap on one of the skeletons."
        }
    }

    /// The position, energy and framing of the dog being followed, under the picture.
    private var cameraStatus: some View {
        VStack(spacing: 2) {
            Text(cameraStatusText)
                .font(.caption.weight(camera.posture == nil || camera.isChoosingDog ? .regular : .semibold))
            if let energy = camera.energy, camera.mainDog != nil, !camera.isChoosingDog {
                Label("Energy: \(energy.label)", systemImage: energy.systemImage)
                    .font(.caption.weight(.semibold))
                    .contentTransition(.opacity)
                    .animation(.default, value: energy)
            }
            if isShowingOffScreenWarning && camera.mainDog != nil && !camera.isChoosingDog {
                Label("Dog not fully in the frame", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
        .frame(maxWidth: .infinity)
    }

    // MARK: - Recording

    /// Starts recording the session, once Photos access is allowed (recordings are kept there).
    private func startRecording() async {
        guard await RecordingLibrary.requestAccess() else {
            showNotice(
                "Pup Journal needs Photos access to save recordings. Turn it on in Settings.",
                systemImage: "exclamationmark.triangle")
            return
        }
        camera.startRecording()
    }

    /// Stops recording, moves the video into Photos, and adds it to today's journal.
    private func finishRecording() async {
        let startedAt = camera.recordingStartedAt ?? .now
        isSavingRecording = true
        defer { isSavingRecording = false }
        guard let video = await camera.stopRecording() else {
            showNotice("Nothing was recorded. Try again.", systemImage: "exclamationmark.triangle")
            return
        }
        do {
            let assetID = try await RecordingLibrary.save(video)
            modelContext.insert(SessionRecording(date: startedAt, duration: video.duration, photosAssetID: assetID))
            try? modelContext.save()
            showNotice("Saved to Photos and today's journal.")
        } catch {
            try? FileManager.default.removeItem(at: video.url)
            showNotice(
                "Couldn't save the video to Photos (\(error.localizedDescription)).",
                systemImage: "exclamationmark.triangle")
        }
    }

    /// Shows a short message on the camera picture, then removes it.
    private func showNotice(_ text: String, systemImage: String = "checkmark.circle") {
        let shown = CameraNotice(text: text, systemImage: systemImage)
        notice = shown
        Task {
            try? await Task.sleep(for: .seconds(3))
            if notice == shown { notice = nil }
        }
    }

    private var cameraStatusText: String {
        if camera.isChoosingDog {
            if camera.frozenFrame == nil { return "Holding the picture…" }
            return chooseDogHint ?? "Tap your dog on the picture."
        }
        if camera.cantTellWhichDog { return "Lost your dog. Tap My dog to choose it again." }
        if case .lost = camera.chosenDog { return "Can't see your dog. Point the camera at it." }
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
            let command = session.heard(commandName, expectedPosture: expected, currentPosture: camera.posture)
            CommandAttempt.save(command, in: modelContext)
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

/// A short message shown on the camera picture, with an icon saying whether it went well.
struct CameraNotice: Equatable {
    let text: String
    let systemImage: String
}

/// Starts and stops recording the session; while recording it shows how long it has run.
struct RecordButton: View {
    /// When recording started, or nil when not recording.
    let startedAt: Date?
    let isSaving: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isSaving {
                    Label("Saving…", systemImage: "arrow.down.circle")
                } else if let startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        let elapsed = Duration.seconds(max(0, context.date.timeIntervalSince(startedAt)))
                        Label("Stop \(elapsed.formatted(.time(pattern: .minuteSecond)))", systemImage: "stop.circle.fill")
                            .monospacedDigit()
                    }
                } else {
                    Label("Record", systemImage: "record.circle")
                }
            }
            .frame(minWidth: 100, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .disabled(isSaving)
        .accessibilityLabel(startedAt == nil ? "Record this session" : "Stop recording")
    }
}
