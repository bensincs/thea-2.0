---
title: Meetings and camera
about: How Thea joins Teams and Zoom, and appears on your webcam.
order: 4
---

## Bringing her into Teams or Zoom

On the **Sound** page, turn on **Use Thea in other apps**. It asks for your Mac password once and adds
two devices:

- **Thea Mic**: your microphone, plus her voice. Choose it as the other app's microphone.
- **Thea Speaker**: plays to your speakers, and lets her hear. Choose it as the other app's speaker.

The Thea app does the mixing, so it must be running. **⌃⌥M** hides her voice from everyone else.

## Meeting mode

Turns on by itself when another app uses those devices, or by hand on the Sound page. Then:

- **She is silent unless named.** This part is an instruction to the voice model, checked with real
  calls, so it is very reliable rather than certain.
- **Only you can give orders.** The server enforces this: a request goes to the brain only if it was
  spoken on your own microphone.
- **Your things stay private.** Job news waits, and she is given your name but no memories or history.

**How she knows it is you:** by which stream the sound came from, not by recognising your voice.
Your microphone and the meeting arrive separately. Sound from the meeting is anonymous; anything heard
while the meeting is silent was you, however short.

**So wear headphones.** If the meeting plays out loud into your microphone, other people sound like you.
Anyone else at your microphone counts as you too.

## Thea Camera

A webcam you can choose in any app: you, with her in the room. Install it from the **Camera** page; the
app must be in `/Applications` and [signed by an Apple Developer team](development.md#building-the-apps). Your real webcam
is on only while an app is using it, or while you ask to see yourself on the page.

The page shows the picture others see. Click something, there or in the list beside it, to edit it; drag
it to move it. The page starts with an empty room, and **Show me** turns your webcam on.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/camera-dark.png">
  <img src="images/camera-light.png" alt="The Camera page: the picture others see, a list of what is in it, and controls for the one that is chosen">
</picture>

### Thea

She stands on your floor at a size you choose. Her light and reflections come from your room, she casts a
shadow, and people pass in front of her. **Auto fit** works out your webcam's angle from upright edges in the picture
and picks clear floor. Or put her flat in the corner. Finding people and reading the room happen on
your Mac.

### Banner

A notice such as *"Thea is active in this meeting"*, in your words and colour: a strip across the top, a pill,
or a printed sign on the wall behind you.

### Whiteboard

Hers, and always there. Ask her to draw or write at any time, by voice or on WhatsApp. She makes lists
with tick boxes, tables, bar charts, diagrams with icons, and simple pictures, all drawn with
[Excalidraw](https://excalidraw.com)'s own engine, on white. Ask for a change and she redraws only that.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/whiteboard-dark.png">
  <img src="images/whiteboard-light.png" alt="A hand-drawn diagram on her whiteboard">
</picture>

Its switch puts it in the picture: over the whole picture, behind your head; or on the wall as a real
whiteboard. **While it is on, everyone in the call sees whatever is on it.**

Icons are Lucide's, product logos (`logo:`), and any folder of SVG files you put in `~/.local/share/thea/.local/icons/NAME/`
(`NAME:`). Microsoft's Azure icons work well there; their terms do not let us include them.

### Captions

Her words as she says them, beside her or along the bottom. Only hers, only from a call on this Mac: never
what other people say.

### On the wall

Signs and the whiteboard are drawn as solid objects through the same lens as her, with thickness, a frame,
your room's light, a shadow, and your webcam's softness and grain. **Find a clear wall** hangs them.
Under **Fine tuning**: wall angle, camera angle, light, shadow, and whether people pass in front.
