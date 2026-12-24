---
title: The apps
about: What each page of the Mac app is for, and the iPhone app.
order: 3
---

One Swift package in `apps/apple` makes the Mac, iPhone and iPad apps. They hold no secrets and no
history of their own: everything comes from her server.

## Mac

She lives in the menu bar. Click her, or press **⌃⌥T** anywhere, to talk; press it again to mute.

The pop-up has only what you need mid-call: talk, mute, camera, screen, end, and Meeting mode. The
window has the rest.

| Page | What it is for |
| --- | --- |
| **Today** | What needs you, what she is working on, what is coming up, what is finished. Answer her questions here. |
| **Whiteboard** | What she last drew. Save it as a picture or an Excalidraw file, or wipe it. |
| **Conversation** | Everything you have both said, on every device, by day |
| **Memory** | Your name, what she remembers, and her personality. Change or remove anything. |
| **Appearance** | Her colour and head size, light or dark, and showing her on your desktop |
| **WhatsApp** | Pairing, and who may message her |
| **Sound** | Her microphone and speaker, Meeting mode, using her in other apps, shortcuts |
| **Camera** | [Thea Camera](meetings.md#thea-camera) |
| **Server** | [Connection, voice, brain, workers and backups](server.md#settings) |
| **Updates** | [Changes she has made to herself](self-updates.md) |

Appearance keeps two kinds of setting apart. Her colour and head size are kept by the server, so she
is the same everywhere; you can also just ask her to change. Theme and desktop settings belong to
each Mac. **⌃⌥M** hides her voice from other people in a meeting.

## iPhone and iPad

Only talking: Talk, Mute, Camera, End. Calls carry on while the phone is locked; the camera stops
when you leave the app. The gear has her address and light or dark.

**Action Button:** Settings → Action Button → Shortcut → Thea → *Talk to Thea*. It works from Siri too.
If a call is on another device, it offers to move it.

The icon wears her colour. On the Mac any colour works. iPhones only allow icons that came with the
app, so the closest of nine is used, and iOS shows a message each time it changes. Whether it is light
or dark follows the Home Screen: hold down on it, then **Edit → Customise → Automatic**.

## Building

Needs a Mac with Xcode, and Go for the Tailscale library.

```sh
cd apps/apple
./build.sh                                  # tests, then builds and signs build/Thea.app
./phone.sh simulator                        # builds for the simulator
THEA_TEAM_ID=ABCDE12345 ./phone.sh device   # installs on a connected iPhone
```

Without `THEA_TEAM_ID` the Mac app is signed locally and everything works except Thea Camera, which
macOS allows only from a paid Apple Developer team. With it, Xcode makes the certificate and profiles,
and permissions survive rebuilds. Copy `build/Thea.app` to `/Applications`.

## How she is made

`TheaFigure` is her: one pose model and a ray tracer in Metal, used in the menu bar pop-up, the window,
the desktop, the webcam and the icon. Without a GPU she is drawn flat. She is asleep whenever she
cannot hear you. Only light that belongs to her glass takes her colour, so highlights stay white.

| Target | What it is |
| --- | --- |
| `Thea` | The app's entry point on each system |
| `TheaKit` | Screens, voice client, camera, settings |
| `TheaFigure` | Drawing her, and things on the wall |
| `TheaAudio` | Mixing sound for other apps |
| `TheaCamera` | The virtual webcam extension |
| `Driver/` | The virtual microphone and speaker |
| `TheaProbe` | Draws and checks everything without a microphone, camera or screen |

`Theme.swift` holds every colour, for light and dark, and the parts each page is built from. A test
checks that coloured words can be read in both, whatever colour she is.
