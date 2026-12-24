#!/bin/bash
# Films what theaagent.app shows. Needs the film set (demos/fixture.ts) on 4383 and 4384, freshly started, and a room picture.
#   demos/site.sh ROOM.png   leaves her.mkv, room.mp4, jobs.mp4 and whiteboard.mp4 in demos/clips/site
# The camera's picture is made larger for this only, and put back afterwards.
set -e; cd "$(dirname "$0")/../apps/apple"; f=Sources/TheaKit/Camera.swift; cp $f /tmp/Camera.keep; trap 'cp /tmp/Camera.keep '"$PWD/$f" EXIT
sed -i '' 's/size = CGSize(width: 1280, height: 720)/size = CGSize(width: 2560, height: 1440)/' $f; swift build -c release --product TheaProbe
AT=0.835,0.93,0.6 .build/release/TheaProbe site http://127.0.0.1:4383 "$PWD/../../demos/clips/site" "$1"
