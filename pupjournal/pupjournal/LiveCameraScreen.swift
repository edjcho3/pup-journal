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
    /// Off by default: an outline around the dog is calmer to look at. The skeleton is for
    /// checking how the app reads the dog.
    @AppStorage("showSkeleton") private var showSkeleton = false
    /// Teach mode: record training clips with labels instead of counting reps.
    @State private var isTeaching = false
    @State private var isShowingTrainingClips = false
    /// A training clip that just stopped, waiting for Save or Delete.
    @State private var stoppedClip: StoppedTrainingClip?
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
                .overlay { dogLayer }
                .overlay { RepCountedCheck(repCount: session.reps.count) }
                .overlay(alignment: .top) {
                    // All messages go at the top, so nothing covers the dog.
                    VStack(spacing: 0) {
                        AwaitedCommandBanner(session: session, dogName: dogName)
                        if let notice, !camera.isChoosingDog {
                            BannerLabel(text: notice.text, systemImage: notice.systemImage)
                        }
                    }
                    .padding(8)
                }
                .overlay(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: 8) {
                        cameraStatus
                        Spacer(minLength: 0)
                        chooseDogButton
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
                    if camera.isRecording || camera.trainingClip != nil {
                        RoundedRectangle(cornerRadius: 24).stroke(.red, lineWidth: 4)
                    }
                }
            if isTeaching {
                TeachPanel(
                    recorder: camera.trainingClip, activities: ["Walking", "Chewing"] + commands.map(\.name),
                    isSaving: false
                ) {
                    if camera.trainingClip == nil { camera.startTrainingClip() } else { stopTrainingClip() }
                } onShowClips: {
                    isShowingTrainingClips = true
                }
                .frame(height: 300)
            } else {
                trainingControls
            }
        }
        .padding()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle("Teach", systemImage: "graduationcap", isOn: $isTeaching)
                    .toggleStyle(.button)
                    .disabled(camera.isRecording)
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle("Show skeleton", systemImage: "point.3.connected.trianglepath.dotted", isOn: $showSkeleton)
                    .toggleStyle(.button)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Edit commands", systemImage: "list.bullet") { isEditingCommands = true }
            }
        }
        .sheet(isPresented: $isEditingCommands) { CommandEditorScreen() }
        .sheet(isPresented: $isShowingTrainingClips) { TrainingClipsScreen() }
        .alert(
            "Save training clip?",
            isPresented: Binding(get: { stoppedClip != nil }, set: { if !$0 { stoppedClip = nil } }),
            presenting: stoppedClip
        ) { stopped in
            Button("Save") { saveTrainingClip(stopped.clip) }
            Button("Delete", role: .destructive) { stopped.recorder.discard() }
        } message: { stopped in
            Text("\(Duration.seconds(stopped.clip.duration).formatted(.time(pattern: .minuteSecond))) recorded. \(stopped.clip.summary).")
        }
        .onChange(of: isTeaching) { _, teaching in
            if teaching {
                // The command table is hidden while teaching, so nothing is counted.
                listener.stop()
                session.cancelAwaited()
            } else if camera.trainingClip != nil {
                stopTrainingClip()
            }
        }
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
            // There's no screen left to ask on, so a training clip being recorded is kept.
            if let recorder = camera.stopTrainingClip() { saveTrainingClip(recorder.finish()) }
        }
    }

    /// The command table with the Listen and Record buttons, shown when not teaching.
    private var trainingControls: some View {
        VStack(spacing: 10) {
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
    }

    // MARK: - Training clips

    /// Stops the training clip and asks whether to keep it.
    private func stopTrainingClip() {
        guard let recorder = camera.stopTrainingClip() else { return }
        stoppedClip = StoppedTrainingClip(recorder: recorder, clip: recorder.finish())
    }

    private func saveTrainingClip(_ clip: TrainingClip) {
        do {
            try TrainingClipStore.save(clip)
            showNotice("Training clip saved. Tap Clips to see or send it.")
        } catch {
            showNotice("Couldn't save the training clip (\(error.localizedDescription)).", systemImage: "exclamationmark.triangle")
        }
    }

    // MARK: - Following one dog

    /// An outline around the dog being read (or its skeleton, when the switch is on), faded
    /// while a chosen dog is briefly missed. While choosing, a still picture covers the live one
    /// with every dog marked, and a tap picks one.
    @ViewBuilder private var dogLayer: some View {
        if camera.isChoosingDog {
            if let frozen = camera.frozenFrame {
                GeometryReader { geometry in
                    ZStack {
                        // Scaled to fill and centered, like the live preview, so the marks line up.
                        Image(decorative: frozen.picture, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                        dogMarks(frozen.dogs, videoSize: frozen.size)
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { location in
                                chooseDog(at: location, in: geometry.size, frameSize: frozen.size)
                            }
                    }
                }
            }
        } else if showSkeleton {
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
        } else if let outline = camera.outline {
            let isHolding = if case .holding = camera.chosenDog { true } else { false }
            DogOutline(box: outline, videoSize: camera.frameSize)
                .opacity(isHolding ? 0.4 : 1)
        }
    }

    /// Skeletons or outlines (per the switch) on every dog in a frozen picture.
    @ViewBuilder private func dogMarks(_ dogs: [DogPose], videoSize: CGSize) -> some View {
        if showSkeleton {
            SkeletonOverlay(dogs: dogs, videoSize: videoSize, pictureFillsBox: true)
        } else {
            ForEach(dogs.indices, id: \.self) { index in
                if let box = dogs[index].bounds { DogOutline(box: box, videoSize: videoSize) }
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
                ? "No dog here. Tap Cancel and try again."
                : "Tap on one of the dogs"
        }
    }

    /// One line under the picture: the dog's position and energy ("Sitting · Calm"), or the one
    /// thing that needs fixing first (in orange).
    private var cameraStatus: some View {
        let (text, isWarning) = cameraStatusLine
        return Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isWarning ? .orange : .primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: .capsule)
            .contentTransition(.opacity)
            .animation(.default, value: text)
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

    private var cameraStatusLine: (text: String, isWarning: Bool) {
        if camera.isChoosingDog {
            if camera.frozenFrame == nil { return ("Holding the picture…", false) }
            return (chooseDogHint ?? "Tap your dog", chooseDogHint != nil)
        }
        if camera.cantTellWhichDog { return ("Lost your dog. Tap My dog.", true) }
        if case .lost = camera.chosenDog { return ("Can't see your dog", true) }
        if camera.dogs.isEmpty { return ("Point the camera at your dog", false) }
        if isShowingOffScreenWarning && camera.mainDog != nil { return ("Dog not fully in the frame", true) }
        if let tilt = camera.tiltDown, !CameraAngle.canReadPosture(tiltDown: tilt) {
            return ("Hold the phone level with your dog", true)
        }
        let position = camera.posture?.label ?? "Position unclear"
        guard let energy = camera.energy, camera.mainDog != nil else { return (position, false) }
        return ("\(position) · \(energy.label)", false)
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

/// A training clip that was just stopped, kept until Save or Delete is tapped.
struct StoppedTrainingClip {
    let recorder: TrainingClipRecorder
    let clip: TrainingClip
}

/// Starts and stops recording the session; while recording it shows how long it has run.
struct RecordButton: View {
    /// When recording started, or nil when not recording.
    let startedAt: Date?
    let isSaving: Bool
    var title = "Record"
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
                    Label(title, systemImage: "record.circle")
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
