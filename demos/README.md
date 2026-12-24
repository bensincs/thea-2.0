# The walkthrough video

`thea.demo.mjs` is the script. The narrated-demo skill turns it into `thea.mp4`. Everything on screen is the
real app with made-up data, and Thea's voice is recorded from real calls. Clips, voices and videos are not kept
in Git. All of this runs on a Mac, from the repository's root, except the fixture, which runs beside the server.

```sh
npx tsx --conditions=development demos/fixture.ts            # the film set: 4383 for the app, 4384 to change things
node demos/voices.mjs ask /tmp/thea-voices                   # voices Maya and Tom
cd apps/apple && swift build -c release --product TheaProbe
.build/release/TheaProbe record http://127.0.0.1:4383 /tmp/thea-voices hello jobs refunds printer glaze remember draw   # a paid call
.build/release/TheaProbe record http://127.0.0.1:4383 /tmp/thea-voices chat named meeting                               # and another
.build/release/TheaProbe film http://127.0.0.1:4383 "$PWD/../../demos/clips" SCENE...   # no scene: all of them
```

- `demos/voices/NAME.wav` holds each trimmed answer, so she moves with her own voice. `demos/room.png` is any
  webcam picture with a person and some floor.
- `demos/phone.sh SIMULATOR_ID` films the iPhone app.
- `node demos/use-voices.mjs /tmp/thea-voices` puts her recordings where the narrator looks for them. Run it after
  changing one of her lines, then `node SKILL/scripts/narrate.mjs demos/thea.demo.mjs`.

`demos/site.sh ROOM.png` films what the website shows. `TheaProbe film URL FOLDER pictures` takes the pictures in the docs.

Last, `python3 demos/level.py demos/thea.mp4 demos/thea.srt OUT.mp4` makes every voice equally loud.
