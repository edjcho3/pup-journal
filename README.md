# Pup Journal

An iPhone app that reads a dog's body language. It finds a dog's ears, eyes,
nose, legs and tail using Apple's Vision animal pose detection, in two modes:

- **Open camera:** the live camera with a skeleton drawn on every dog in view.
- **Review a video:** choose a clip from Photos, tap your dog, and the app plays
  the clip with the skeleton following only that dog.

See [PLAN.md](PLAN.md) for where the project is headed.

## Requirements

- A Mac with Xcode 27 or later
- An iPhone on iOS 26 or later. Dog pose detection does not run in the iOS
  Simulator, so skeletons only appear on a real device.

## Run on an iPhone

1. Open `pupjournal/pupjournal.xcodeproj` in Xcode.
2. Under the `pupjournal` target → **Signing & Capabilities**, choose your own
   team (a free Personal Team works) and, if needed, a unique Bundle Identifier.
3. Connect the iPhone, turn on Developer Mode
   (Settings → Privacy & Security → Developer Mode), select it in the toolbar,
   and press **Run**.

Apps signed with a free Personal Team stop opening after 7 days ("no longer
available"). Reinstall from Xcode to renew it, and reinstall the day before
showing the app to anyone.

## Tests

Run in Xcode with **Product → Test** (⌘U), or from the command line:

```bash
xcodebuild test -project pupjournal/pupjournal.xcodeproj -scheme pupjournal -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO
```

## Mac tools

These run the same pose detection on video files from the Mac and save
annotated frames, for checking accuracy without the iPhone.

`Tools/PoseCheck` reports how often each body part is found:

```bash
swiftc -O Tools/PoseCheck/main.swift -o build/PoseCheck
./build/PoseCheck TestClips/pose-check TestClips/*.MOV
```

`Tools/TrackCheck` runs the app's own tracker. Give it a time and a tap point
(0 to 1 across and down the picture) to follow the dog there:

```bash
swiftc -O Tools/TrackCheck/main.swift pupjournal/pupjournal/{DogPose,DogPoseDetector,CoatColor,ClipAnalyzer,DogTracker}.swift -o build/TrackCheck
./build/TrackCheck TestClips/track-check TestClips/IMG_1902.MOV 2.0 0.54 0.64
```

## Known issue

While testing the camera, the iPhone's camera sometimes went completely blank
(a flat dark gray) in every app, including Apple's Camera app, until the phone
was restarted. It happened after the app had been launched or screenshotted
from the Mac over the cable. If the camera shows a dark box, restart the phone.
