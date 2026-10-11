# Pup Journal

An iPhone app that reads a dog's body language. Choose a video of your dog and
the app finds its ears, eyes, nose, legs and tail in every frame using Apple's
Vision animal pose detection, then plays the video with the skeleton drawn on top.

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

## Tests

Run in Xcode with **Product → Test** (⌘U), or from the command line:

```bash
xcodebuild test -project pupjournal/pupjournal.xcodeproj -scheme pupjournal -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Pose check tool

`Tools/PoseCheck` is a Mac command-line program that runs the same pose
detection on video files and saves annotated frames, for checking accuracy
without the app:

```bash
swiftc -O Tools/PoseCheck/main.swift -o build/PoseCheck
./build/PoseCheck TestClips/pose-check TestClips/*.MOV
```
