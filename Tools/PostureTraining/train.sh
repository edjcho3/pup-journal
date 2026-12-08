#!/bin/zsh
# Retrains the app's position model on every labeled clip and saves it into the app.
# Edward's clips live outside the project (too big for git): set CLIPS to their folder.
set -e
cd "$(dirname "$0")/../.."
CLIPS=${CLIPS:-"$HOME/Desktop/Dog test clips"}
LABELS=Tools/PostureModel/labels
mkdir -p build
swiftc -O Tools/PostureTraining/main.swift \
    pupjournal/pupjournal/{PostureFeatures,DogPose,DogPoseDetector,CoatColor}.swift -o build/PostureTraining
train=(TestClips/side/IMG_2003.MOV Tools/ClipCheck/timelines/IMG_2003.txt)
for labels in $LABELS/IMG_*.txt; do
    name=$(basename $labels .txt)
    videos=("$CLIPS"/$name.(MOV|mov|MP4|mp4)(N))
    if (( ! $#videos )); then echo "No video for $name in $CLIPS"; exit 1; fi
    train+=("$videos[1]" $labels)
done
./build/PostureTraining --train $train \
    --check "$CLIPS/RPReplay_Final1796712671.MP4" $LABELS/RPReplay_Final1796712671.txt \
    --model pupjournal/pupjournal/CosmoPosture.mlmodel \
    --scoreboard pupjournal/pupjournalTests/LabeledSkeletons.json
