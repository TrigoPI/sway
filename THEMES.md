# Making a Sway theme

A Sway theme can be a web page: a folder with an `index.html` that Sway
shows as your wallpaper, behind your desktop icons. Anything a page can do
works (WebGL, canvas, CSS, SVG, any JavaScript library you put in the
folder), and Sway tells the page where your icons and your mouse are, so it
can react to them like Sway's own themes.

## Where themes live

```
~/Library/Application Support/Sway/Themes/
    My Theme/
        index.html      required, at the folder's top
        theme.json      optional: { "name": "My Theme", "author": "You" }
        preview.png     optional: the picture the Sway window shows (16:10)
        …               anything else the page loads (scripts, images, shaders)
```

Choose **Aesthetic › Open Themes Folder…** in Sway's menu, or **Open
Themes Folder** in the Sway window's Web Themes, to get there. Every folder
with an `index.html` shows in the Aesthetic menu and in the window's
gallery, with its `preview.png` (or `preview.jpg`), else a picture of the
page taken when the window opens. After editing a theme's files, choose
**Aesthetic › Reload Themes** (or **Reload** in the window).

Sway installs three themes there to start from: **Image** (a picture of
your own), **Shader** (a commented WebGL starter) and **Dots** (Sway's Dots
theme rebuilt as a page, a full example). Edit them, or copy one to a new
folder.

## Sharing a theme

A `.sway` file is a theme in one file: a zip of its folder, renamed. In
Finder, right-click the theme's folder, choose **Compress**, and rename the
`.zip` to `.sway`. Double-clicking a `.sway` file offers to install it;
**Aesthetic › Import Theme…** takes a `.sway` file or a folder, and so does
the Sway window, dropped on it. A theme
installed under a name already taken replaces that one, after asking.

## What a theme can and cannot do

- It runs **offline**: requests to the network (`http`, `https`, `ws`,
  `wss`) are blocked. Put every file it needs in its folder.
- It reads **only its own folder**.
- It gets **no mouse or keyboard events**: clicks go to your desktop icons.
  Sway sends the mouse's position instead (below).
- It is **paused** while the desktop is hidden (a full-screen app, windows
  covering it).

## The bridge

Sway defines a `sway` object before your page's scripts run.

### `sway.on(event, handler)`

Calls `handler` with the event's value each time it changes, and right away
with the last value if there is one.

| Event | Value |
|---|---|
| `'icons'` | The desktop icons on this screen: an array of `{ x, y, w, h }`, in CSS pixels from the top left, like `clientX`/`clientY`. Sent when icons move. |
| `'pointer'` | The mouse: `{ x, y }` in the same coordinates, or `null` when it is on another screen. Sent at most once a display frame while it moves. |
| `'sun'` | The sun: `{ elevation, day, night, rising, moon }`. `elevation` in degrees (negative at night); `day` from sunrise (0) to sunset (1), `null` at night; `night` from sunset (0) to sunrise (1), `null` by day; `rising` true from its lowest (around midnight) to its highest (noon); `moon` the moon's phase (0 new, 0.5 full). Sent every 30 s. The real sun when a city is set in the Meadow theme's Weather menu, otherwise a sun rising at 7:00 and setting at 19:30. |
| `'visibility'` | `true` or `false`: whether the desktop can be seen. |

```js
sway.on('icons', icons => { /* lay things out around them */ });
sway.on('pointer', p => { if (p) { /* p.x, p.y */ } });
```

### `sway.loop(draw, { idleFps = 20, activeFps = 30 })`

Runs your drawing. `draw(dt, time)` gets the seconds since the last frame
(at most 0.1) and the time in seconds, and returns whether something moves
fast (a ripple spreading, things fleeing the mouse):

- `true`: the next frame comes at `activeFps`;
- `false`: at `idleFps`, enough for slow drifting.

Moving the mouse wakes the loop at once. It stops while the desktop is
hidden. Use it rather than your own `requestAnimationFrame` loop: Sway runs
all day behind everything, and drawing at 60 fps without need costs far more
CPU than a theme should.

```js
sway.loop((dt, time) => {
  // draw…
  return somethingMovesFast;
}, { idleFps: 20 });
```

## Keeping it light

Sway's own themes use a few percent of one core. Measured on a MacBook Air
M1, idle and with the mouse moving:

| | Idle | Mouse moving |
|---|---|---|
| A still page (Image) | ~1% | ~1% |
| One fragment shader (Shader) | ~14% | ~24% |
| 3,000 dots in WebGL (Dots) | ~14% | ~25% |
| The same dots in Canvas 2D | ~40% | ~55% |

- **Draw with WebGL, not Canvas 2D.** Thousands of 2D drawing calls a frame
  are the costliest thing a theme can do.
- **Let the GPU do the work**: one full-screen fragment shader fed a few
  uniforms is the cheapest way to animate everything.
- **Return `false` from `draw`** whenever nothing moves fast, and keep
  `idleFps` low.
- **Draw nothing when nothing changes**: a still picture costs almost
  nothing.

## Trying a page from anywhere

Launch Sway from Terminal with `SWAY_WEB_THEME` set to show any page,
whatever the menu says, and `SWAY_WEB_FPS=1` to log its frame rate every
5 s:

```sh
SWAY_WEB_THEME=~/Desktop/my-theme/index.html SWAY_WEB_FPS=1 /Applications/Sway.app/Contents/MacOS/Sway
```

Errors in the page go to the log too:

```sh
log stream --predicate 'process == "Sway"'
```
