<img src="pupjournal/pupjournal/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="Pup Journal app icon: a white paw print on green">

# Pup Journal

An iPhone app that helps you train your dog hands-free. Say "Cosmo, sit" and it
listens for the command, watches your dog through the camera, and counts the rep
when he does it.

**Swift · SwiftUI · Vision · Core ML · Create ML · Speech · SwiftData**

Speech, vision and the trained model all run on the phone. There is no server and
no account.

## Features

- **Voice commands.** Responds while you are still talking, and accepts common
  mishearings such as "layout" for "lay".
- **Automatic rep counting.** Counts a rep once the dog holds the position for
  half a second, and ignores positions he was already in.
- **Follows one dog.** Tap your dog once, and other dogs in the room don't affect
  his position, energy or reps.
- **Live body language.** Shows sitting, lying down or standing, and whether he
  is calm, active or very active.
- **Progress over time.** A calendar shows success rate and response time for
  each command, compared with the month before.
- **Teach mode.** Record short labeled clips on the phone, then use them to
  retrain the model.

## Problems worth solving

**Reading a dog's position from any angle.** Hand-written rules worked from the
side but read only about 3 in 10 frames correctly across all my videos, and each
fix broke another case. I replaced them with a model trained on the dog's joints
instead of the picture, so the room, light and fur don't matter.

| Measured on videos the model never trained on | Frames read correctly |
|---|---|
| Hand-written rules | 3.1 in 10 |
| First trained model | 6.6 in 10 |
| Current model, same videos | 7.1 in 10 |
| Current model, all 29 clips, including harder ones added later | 6.2 in 10 |

Frames where no skeleton was found count as wrong. The goal is 8 to 9 in 10. The
hardest cases are a dog lying on his side, or lying head-up facing the phone.

**Keeping track of the right dog.** Vision finds every dog but can't say which is
which. The app follows yours by position, and finds him again by coat color after
he leaves the picture. On a video with three dogs, it went from following the
right one in 39% of the frames where he was clearly visible to 85%.

**Counting only real reps.** Panning the camera away and back used to count a rep
that never happened. If the dog was already in position when the command was
given, the app now has to see him in a different one first.

## How it works

1. On-device speech recognition picks the command out of what you say.
2. Vision finds the joints of each dog in the frame, and the tracker picks yours.
3. A Create ML model reads the position from those joints.
4. When the position matches the command, the rep is saved with SwiftData.

The `Tools` folder has Mac command-line programs that run the app's own code on
recorded videos, to train the model and measure each change before it reaches the
phone. The app also has 107 automated tests.

## How it was built

I built Pup Journal with Claude Code, which wrote most of the code. I designed the
app, decided how each feature should behave, filmed and labeled the training
videos, and tested every version on my iPhone with my dog, Cosmo.

## Run it

You need a Mac with Xcode 27 or later and an iPhone on iOS 26 or later. Dog
detection doesn't work in the iOS Simulator.

1. Open `pupjournal/pupjournal.xcodeproj` in Xcode.
2. Under **Signing & Capabilities**, choose your team and a unique Bundle
   Identifier. A free Personal Team works.
3. Connect your iPhone, turn on Developer Mode, and press **Run**.

To run the tests:

```bash
xcodebuild test -project pupjournal/pupjournal.xcodeproj -scheme pupjournal -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO
```

The training videos aren't included because they were filmed at home. The labels
and the trained model are.
