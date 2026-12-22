# Sway

A live macOS wallpaper that sways, makes way for the mouse and flows around
your desktop icons. Sway runs from the menu bar; pick its look under
**Aesthetic**:

- **Dots** — a field of dots that scatters around the mouse.
- **Monstera** — monstera leaves growing in from the edges, bending away from
  the mouse and your icons.
- **Water** — a clear tropical lagoon with drifting caustics; the mouse leaves ripples
  that echo off your icons.
- **Mountains** — a pastel mountain range with mist drifting in its valleys,
  under the sky of your time of day; it shifts gently with the mouse.
- **Aurora** — northern lights waving over a still lake at night; the mouse
  leaves rings on the water.
- **Zen Garden** — raked sand seen from above, your icons on patches of
  grass in rings of furrows; a clear stream runs through it among a pine,
  bushes and tall grass that bend as your mouse brushes them; it rakes a
  groove that fills in slowly, and now and then a maple leaf falls.

Or make your own: a theme can be a web page (WebGL, canvas, CSS…) that
knows where your icons and your mouse are. Sway comes with three to start
from (a picture of your own, a shader, the dots), lists them under
**Aesthetic**, and installs shared ones from `.sway` files. See
[THEMES.md](THEMES.md).

Requires macOS 14 or later, on Apple silicon or Intel.

## Install

1. Download `Sway-<version>.zip` from the
   [latest release](https://github.com/TrigoPI/sway/releases/latest) and unzip it.
2. Move `Sway.app` to `/Applications`.
3. Sway is not notarized yet, so macOS blocks the first launch. Either
   right-click the app and choose **Open**, or run:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Sway.app
   ```

4. On first launch, allow Sway to control Finder: it reads where your desktop
   icons are.

## Build

```sh
./scripts/build-app.sh
open build/Sway.app
```

This builds a universal app at `build/Sway.app` and a zip next to it.

## Contributing and releases

Sway follows GitHub flow:

- `main` is always releasable. Work happens on a branch named after its issue
  (for example `12-color-themes`) and lands through a pull request.
- The version is `CFBundleShortVersionString` in `Resources/Info.plist`, in
  [semver](https://semver.org). Bump it in the pull request when the change
  should ship: patch for fixes, minor for features, major for breaking changes.
- Every push to `main` builds the app and publishes it as release
  `v<version>`. If that release already exists, nothing is published; the
  pull request check warns about this before merging. Pushes that only change
  Markdown files (README, CLAUDE.md) skip the build and release entirely.
