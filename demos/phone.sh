#!/bin/bash
# Films the iPhone app in the simulator, using a throwaway change that opens each screen, and sets it in a phone frame.
# Needs demos/fixture.ts on 4383 and 4384, and `TheaProbe film URL demos/clips frames` run first. Pass a simulator's UDID.
cd "$(dirname "$0")/../apps/apple"; clips=$PWD/../../demos/clips; D=$1; B=dev.bensinclair.thea; f=Sources/TheaKit/PhoneView.swift; cp $f /tmp/PhoneView.keep
sed -i '' 's/@State private var editing = false/@State private var editing = UserDefaults.standard.bool(forKey: "filmSettings")/; s/if ready { model.start() } else/if ready { model.start(); if UserDefaults.standard.bool(forKey: "filmCall") { Task { try? await Task.sleep(for: .seconds(3)); model.previewCall(true, meeting: false) } } } else/' $f
./phone.sh simulator > /tmp/phone.log 2>&1; echo "built $?"; cp /tmp/PhoneView.keep $f
xcrun simctl boot $D 2>/dev/null; xcrun simctl bootstatus $D > /dev/null; xcrun simctl status_bar $D override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4
xcrun simctl install $D build/phone/derived/Build/Products/Release-iphonesimulator/Thea.app; xcrun simctl spawn $D defaults delete $B style 2>/dev/null; xcrun simctl spawn $D defaults write $B server -string http://127.0.0.1:4383
record() { xcrun simctl terminate $D $B 2>/dev/null; xcrun simctl launch $D $B "${@:2}" > /dev/null; sleep 6; rm -f /tmp/$1.mov; xcrun simctl io $D recordVideo --codec h264 --force /tmp/$1.mov > /dev/null 2>&1 & local p=$!; sleep 11; kill -INT $p; wait $p; }
cue() { curl -s -X POST -d "$2" http://127.0.0.1:4384/$1 > /dev/null; }
record ready -theme dark; record call -theme dark -filmCall YES; record call-light -theme light -filmCall YES; record settings-dark -theme dark -filmSettings YES; record settings-light -theme light -filmSettings YES
cue call '{"state":"listening","session":"elsewhere","device":"mac"}'; record elsewhere -theme dark; cue call '{"state":"off"}'
one() { ffmpeg -y -v error -f lavfi -i color=black:s=1920x1080:r=30 -i /tmp/$1.mov -i $clips/phone-frame.png -filter_complex "[1]fps=30,scale=402:874[v];[0][v]overlay=759:34:shortest=1[a];[a][2]overlay" -t 10 -c:v libx264 -crf 15 -pix_fmt yuv420p $clips/phone-$1.mp4; }
two() { ffmpeg -y -v error -f lavfi -i color=black:s=1920x1080:r=30 -i /tmp/$2.mov -i /tmp/$3.mov -i $clips/phones-frame.png -filter_complex "[1]fps=30,scale=402:874[v];[2]fps=30,scale=402:874[w];[0][v]overlay=459:34:shortest=1[a];[a][w]overlay=1059:34:shortest=1[b];[b][3]overlay" -t 10 -c:v libx264 -crf 15 -pix_fmt yuv420p $clips/phone-$1.mp4; }
one ready; one call; one elsewhere; two themes settings-light settings-dark; two calls call-light call; xcrun simctl status_bar $D clear; xcrun simctl shutdown $D; ls $clips/phone-*.mp4
