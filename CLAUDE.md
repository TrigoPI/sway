# Sway

A live macOS wallpaper that sways, makes way for the mouse and flows around
the desktop icons, in a choice of looks (themes). It runs as a menu bar app (`LSUIElement`),
macOS 14+, universal (arm64 + x86_64).

## Layout

Swift + AppKit + SpriteKit, no dependencies. `Package.swift` has four targets:
the app (`Sway`), the engine it imports (`SwayEngine`, also a library
product) and a virtual camera that reuses the engine (`SwayCam` and its
camera extension, `SwayCamExtension`). SwiftPM only compiles the last two;
`SwayCam.xcodeproj` builds and signs them.

- `Sources/Sway/` — the wallpaper app (the `Sway` executable).
  - `App/` — the app around the wallpaper.
    - `AppDelegate.swift` — one `DesktopWindow` per screen, the menu bar item
      (Open Sway… ⌘,; Aesthetic submenu, laid out each time it opens: native
      themes, web themes, Import Theme…, Open Themes Folder…, Reload Themes;
      icon-area outlines, native themes only), rebuilds windows when the
      model's aesthetic changes or a screen's frame or scale really does
      (macOS also sends `didChangeScreenParameters` for nothing); opens
      `.sway` files; shows the Sway window when the app is opened again and
      at the very first launch (`swayWindowIntroduced`).
    - `SettingsMigration.swift` — copies the settings once from the bundle
      identifier used up to 0.15 (`local.sway.Sway`); runs first in
      `main.swift`, before anything reads a setting.
    - `AppModel.swift` — what the user chose and what can be done about it
      (the aesthetic, the web themes, the weather, the icon areas'
      outlines; install, reload, trash a web theme, set the place), an
      `ObservableObject` the menu and the Sway window both read, so they
      always agree. The app delegate turns its changes into windows.
    - `DesktopWindow.swift` — borderless window at desktop level, above the
      system wallpaper and below Finder's icons; ignores the mouse so clicks
      reach Finder; stops rendering when occluded. Shows a native theme in a
      SpriteKit scene (`scene`) or a web theme's page (`scene` is nil).
    - `WebWallpaperView.swift` — a web theme: the page in a `WKWebView`
      (network blocked by a `WKContentRuleList`, only its folder readable)
      and the bridge, a script injected before the page's: `sway.on('icons'
      | 'pointer' | 'sun' | 'visibility')` and `sway.loop(draw, { idleFps,
      activeFps })`, which skips display frames down to `activeFps` (30)
      while `draw` returns true and runs at `idleFps` otherwise. The mouse
      comes from global and local monitors, sent at most once a display
      frame; the sun every 30 s from the place given for the weather
      (`WeatherController.givenCoordinate`, like the Ocean); page errors go
      to the log. WebKit stops rendering a covered window by itself,
      whatever `SWAY_IGNORE_OCCLUSION` says: measure a web theme with the
      desktop visible. `SWAY_WEB_THEME=/path/to/page.html` shows any page,
      `SWAY_WEB_FPS=1` logs its frame rate. `THEMES.md` is the authors'
      guide; keep it in step with the bridge.
    - `WebThemeLibrary.swift` — `WebTheme` (a folder with `index.html`, an
      optional `theme.json` for `name` and `author`), the themes folder
      (`~/Library/Application Support/Sway/Themes/`), the bundled themes
      installed there once each (`webTemplatesInstalled`; `THEMES.md` copied
      every launch), and `Aesthetic` (native or web; a web theme is saved by
      folder name as `webTheme`, next to the native `theme`).
    - `WebThemeInstaller.swift` — installs a theme from a folder or a
      `.sway` file (a zip, `index.html` at its root or in one top folder;
      the type `io.github.trigopi.sway.theme` is declared in Info.plist),
      unzipped with `ditto`, symbolic links removed, 200 MB at most.
    - `DesktopIconTracker.swift` — polls Finder over Apple Events (`NSAppleScript`)
      for icon positions. Needs the Automation permission for Finder.
    - `WeatherController.swift`, `LocationProvider.swift`, `OpenMeteo.swift` —
      the Meadow's real weather. The Weather submenu (shown only with Meadow)
      picks Auto or a forced `Weather`, saved in `UserDefaults` (`weather`).
      In Auto, the place comes from `SWAY_LOCATION=lat,lon`, else a city the
      user typed (`weatherPlace`, geocoded by Open-Meteo), else Location
      Services at kilometre accuracy (offered the city dialog once if
      refused, `weatherAskedForPlace`); the weather is fetched from Open-Meteo
      every 20 min and on wake, with back-off on failure. Only the coordinate
      rounded to 2 decimals leaves the Mac; other themes make no request and
      never ask for the location. The coordinate also gives `SunClock` the
      real sunrise and sunset.
  - `Window/` — the Sway window, in SwiftUI (`SwayWindowController` hosts
    it in an `NSWindow`; its content is dropped when it closes, so nothing
    in it runs behind it). A sidebar of sections: Gallery (the theme on the
    desktop in a large card, then every theme as a card; a click shows it,
    a theme dropped on it is installed), Web Themes (import, folder,
    reload, show in Finder, Trash, the guide), Weather (Auto or forced, as
    tiles; the place), General (open at login with `SMAppService`, Finder
    and Location permissions read without asking, icon areas), About.
    - `ThemePreviews.swift` — the cards' pictures, taken once each while the
      window is open, one per turn of the run loop: a native theme laid out
      at 1440×900, stepped 8 s and drawn by `SKRenderer`; a web theme's
      `preview.png`, else its page captured off screen.
    - `ThemeCard.swift` — a card; `LiveTheme` plays a native theme in a
      small `SKView` (scene at 1440×900, `.aspectFill`, the mouse mapped
      into it) only while the card is hovered, about 12% of a core then.
    - `GalleryItem.swift` — a native or web theme with its blurb and tags
      (the native themes' are here, in the app, not in the engine).
- `Sources/SwayEngine/` — the engine and the themes, a library the app
  imports, so another app in this package can reuse them. What an app uses
  is marked `package`, never `public`; the rest stays internal.
  - `Engine/` — what every theme runs in.
    - `WallpaperScene.swift` — the SpriteKit scene shared by all themes: frame
      loop, pointer (the app says what it follows: the mouse, or SwayCam's
      person), icon areas, person areas, adaptive frame rate.
    - `Theme.swift` — the `Theme` protocol, `ThemeKind` (the menu's list, saved
      in `UserDefaults`) and the shared `repulsion` helper. Person areas
      (`setPersonAreas`, SwayCam only, may change every frame) feed only
      what moves; anything laid out around icons ignores them. A new
      theme should hand them to whatever flows around the icons.
  - `Shared/` — pieces more than one theme uses.
    - `Fish.swift` — fish (slow wandering, fleeing only a moving mouse, so
      they never keep the full frame rate on their own). `FishSchool` takes
      its look (count, size, textures, shadow) from a `FishSchool.Look`; the
      swimming is shared by the Water and Pond themes.
    - `Random.swift` — `SeededRandom` (SplitMix64), so a seed always draws the
      same picture; seeding from an icon's frame keeps an icon's look while it
      stays put.
    - `Bitmap.swift` — the sRGB bitmap every texture is drawn into, the
      texture made from it, and `atlas` (images packed so they draw in one
      pass); pixel art passes `antialiased: false` and `.nearest`.
    - `PixelArt.swift` — `Pixel`, `PixelCanvas` (a bitmap set one pixel at a
      time, in an exact palette), `ValueNoise` (soft cloud shapes from a seed),
      `bayer` (ordered dither) and `smoothstep`.
    - `SwayingBlade.swift` — the sway the pond's reeds and tufts and the
      forest's plants share: one sprite turning about its foot, a fixed
      breeze and a spring for the mouse that stops integrating at rest, tuned
      per kind by a `SwayingBlade.Tuning`; `sway` gives the angle alone, for a
      blade drawn another way.
    - `MouseStir.swift` — how much a moving mouse stirs a theme: rises with
      its speed, fades once it slows (Space's lens, Forest's parting leaves).
    - `Fireflies.swift` — fireflies (and optional glowing moths) that drift
      and blink in an area, keep clear of the icons and scatter from a moving
      mouse; only fleeing ones ask for the full frame rate. `Fireflies.Look`
      sets what differs per theme (area, density, moths, blend mode);
      `setIntensity` thins and dims them, and hides them at 0. Used by Forest
      and Meadow.
    - `PixelatedLayer.swift` — pixelates its content as a whole: an
      `SKEffectNode` whose content is shrunk by the art pixel's size, so the
      effect renders at about one texel per art pixel, and a shader draws each
      texel as a block. A clear sprite past the screen's edges (`bleed`) keeps
      the effect's frame still: when that frame changes, SpriteKit makes its
      render again, which costs several points of CPU. Call `refresh()` each
      frame. Used by Pond and Ocean.
    - `SmoothShootingStars.swift` — smooth shooting stars (a streak drawn once,
      added to the sky), now and then as `welcome` allows; full frame rate
      while one is out. Used by Mountains and Aurora.
    - `SunClock.swift` — where the sun stands at a moment: real with a
      coordinate, from fixed sunrise/sunset hours without; reads the wall
      clock unless `SWAY_TIME` / `SWAY_TIME_SPEED` override it. Used by
      Meadow and Ocean.
  - `Themes/<Name>/` — one folder per theme.
    - `Dots/DotsTheme.swift` — the dot field.
    - `Monstera/` (`MonsteraTheme`, `MonsteraLeaf`) — leaves from the edges, each
      a damped pendulum around its stem; leaves are drawn procedurally from a
      seed. A leaf that cannot bend off an icon fades instead.
    - `Water/WaterTheme.swift` — one full-screen sprite with a fragment shader
      (caustics + up to 10 ripples passed as uniforms); the CPU only ages the
      ripples. SpriteKit shaders compile at runtime and only log on failure:
      no global `const`, use `#define`, and no early `return` in `main`.
    - `Water/Island.swift` — the Water theme's sand islands under the icons: the
      shore's signed distance is drawn into a texture only when icons move,
      and a shader turns it into sand, shallows and foam.
    - `Water/SeaFloor.swift` — the Water theme's floor details (pebbles, shells,
      starfish, coral), drawn once into the water sprite's texture, transparent
      elsewhere; the shader lays them over the lagoon's colour.
    - `Water/Palm.swift` — palm trees on the islands, placed from a seed taken from
      the icons' positions, crowns kept clear of every icon area; the sway
      never asks for the full frame rate.
    - `Water/Seaweed.swift` — the Water theme's seaweed: fronds swaying in a swell
      on a fixed curve, a spring for the mouse.
    - `Pond/PondTheme.swift` — a pixel-art koi pond in three-quarter view. The
      water plane is squashed vertically (`Perspective`); upright things are
      drawn in screen space, lower on screen in front. Everything sits in one
      `PixelatedLayer` (in `Shared/`). Pond textures are drawn without
      antialiasing and with `.nearest` filtering.
    - `Pond/PondFloor.swift`, `Koi.swift`, `LilyPads.swift`, `Reeds.swift` — the
      pond's stems under the water (drawn once into the water's texture), its
      koi (a `FishSchool.Look`), its floating pads and leaves (springs to
      resting places kept clear of the icons), and its reeds (a clump under an
      icon fades out).
    - `Pond/IconTufts.swift` — the pond's grass tufts and floating leaves around
      each icon, placed from a seed taken from the icon's frame and laid out
      again only when icons move; each tuft is a `SwayingBlade`, its textures
      packed in one atlas so they draw in one pass.
    - `Space/SpaceTheme.swift` + `SpaceSky.swift` — deep space in pixel art. The sky
      and the galaxy (face-on) are drawn once at one texel per art pixel in an
      exact palette (`PixelCanvas`, in `Shared/`); one full-screen shader tilts, turns and
      gently warps the galaxy (on loops of `u_t`, so it costs no CPU),
      twinkles the stars and bends the sky around a moving mouse (a
      lens). The sky stays on the 4-point grid; the galaxy is sampled at each
      screen point so its blocks turn smoothly instead of flickering from cell
      to cell. The CPU only passes an angle and the lens.
    - `Space/SpaceArt.swift`, `Sparkles.swift`, `Moons.swift` — the Space theme's
      sprites, drawn once and packed in one atlas: cross-shaped sparkles that
      flare by swapping textures, shooting stars on the grid's diagonal, and a
      moon orbiting each icon (seeded by its frame), gliding off the grid so it
      moves smoothly.
    - `Forest/ForestTheme.swift` + `ForestBackdrop.swift` — an enchanted forest
      at night in pixel art. The backdrop is drawn once at one texel per art
      pixel in two layers: what stands still (depths, trunks, ground, path,
      rocks, glowing specks) is the sprite's texture, the foliage a second
      texture. One shader shifts the foliage by whole art pixels to sway it
      (on loops of `u_t`) and part it around a moving mouse, and twinkles
      what glows: glowing things are the only texels above
      `ForestBackdrop.Tuning.glowLuminance`, so keep other colours under it.
    - `Forest/ForestArt.swift`, `IconButterflies.swift` — the Forest theme's
      sprites, drawn once and packed in one atlas: the shared fireflies and
      glowing moths (`Fireflies.Look.forest`), and glowing butterflies looping around each icon
      (seeded by its frame), flapping by swapping textures.
    - `Forest/GlowingPlants.swift` — glowing plants on the lawn in the middle
      (between the bushes and the ferns, off `ForestBackdrop.path`), each a
      `SwayingBlade` that bends by swapping frames drawn with the stem bent
      (one per art pixel the tip leans), so it stays on the grid; a brushed
      plant flares its light and shakes off motes of dust. A plant an icon
      area overlaps fades out.
    - `Meadow/MeadowTheme.swift` + `MeadowBackdrop.swift` + `MeadowClouds.swift` —
      a sunny meadow in pixel art. One full-screen shader draws the sky in
      bands (its colours are uniforms, so a palette can drive them), two cloud
      layers drawn once into textures twice the screen's width and gliding
      smoothly on a loop of `u_t` (sampled at each screen point, not each
      cell, so they never step by whole art pixels), the still layer and the tree crowns
      swaying by whole art pixels. The trees do **not** part around the mouse.
    - `Meadow/MeadowWind.swift` — the wind the theme owns: a `strength`
      (0 calm … 1 storm) and a direction, gusts travelling across the screen;
      the grass and the leaves read it.
    - `Meadow/MeadowGrass.swift`, `MeadowLeaves.swift` — tufts on the lawn
      (which rises to `MeadowBackdrop.Tuning.ground`, high enough that the
      Dock leaves some of it in view; the horizon, the sun's foot, the bolts'
      foot and the fireflies' area sit above it), each a `SwayingBlade` bent by swapping frames drawn on the grid (lower
      on screen in front, faded under an icon), and leaves detaching from the
      crowns (`MeadowBackdrop.canopy`), tumbling by swapping textures, carried
      by the wind and fading on the lawn; they drift at the idle frame rate.
    - `Meadow/MeadowPalette.swift`, `MeadowOrb.swift`,
      `MeadowFireflies.swift` — the day/night cycle on the Mac's clock. The
      sun's elevation (`SunClock`, in `Shared/`) (real with a coordinate, from fixed sunrise/sunset
      hours without) picks a palette (sky, clouds, a desaturation and tint
      for the scene, a tint for the sprites, stars, fireflies), applied about
      every 30 s of wall time, never per frame. The shader draws the sun or
      the moon (with its phase) on an arc and the stars; fireflies come out
      at night over the lawn. `SWAY_TIME=HH:MM` fixes the clock and
      `SWAY_TIME_SPEED=n` runs it n times faster, to check any hour.
    - `Engine/Weather.swift`, `Meadow/MeadowWeather.swift`, `MeadowVeil.swift`,
      `MeadowLightning.swift` — the weather. `Weather` is a condition plus
      wind, precipitation and cloud cover, built from Open-Meteo's WMO codes or
      forced (`SWAY_WEATHER=cond[:intensity[:wind]]` overrides everything and
      turns fetching off; a rain or drizzle code with only a trace falling
      under a broken sky reads as dry). The theme blends towards a new
      weather over 5 s, a step each frame at the rate the scene already
      runs: the palette greys under cloud, a cover layer of clouds
      thickens, `MeadowVeil` (one full-screen shader sprite, hidden when
      unused) draws rain, drizzle, snow and fog on loops of `u_t`, snow
      settles on the lawn and the crowns over minutes, the wind drives the
      crowns, clouds, grass and leaves. Thunderstorms flash and sometimes
      strike a bolt; only a flash asks for the full frame rate.
    - `Meadow/MeadowEvent.swift`, `MeadowBirds.swift`, `MeadowButterflies.swift`,
      `MeadowShootingStars.swift`, `MeadowRainbow.swift` — small events that
      come at random when the light and the weather allow (the theme sets
      each one's `welcome`): flocks of birds crossing the sky by day in fair
      weather, butterflies over the lawn on sunny, calm days, shooting stars
      on clear nights, and a rainbow (drawn by the shader, behind the clouds,
      opposite the sun) as a shower ends while the sun is low enough. Only a
      shooting star asks for the full frame rate, for under a second. Their
      seeds mix in the launch's time, except while `SWAY_TIME` is set, and
      `SWAY_MEADOW_EVENT=birds|butterflies|shootingStar|rainbow` starts one
      at launch.
    - `Ocean/OceanTheme.swift` — the open sea in pixel art, seen from the
      side and from well under the surface, which never shows. The water is
      in one `PixelatedLayer` like the Pond: one shader draws it in flat bands
      darkening with depth (dithered on the art pixel grid), light
      shimmering in the top band, rays of light slanting down from the
      surface and caustics (a net of light, `OceanTheme.causticSource`,
      shared with the kelp's shader) wavering through the upper water, on
      loops of `u_t`. The fish are **not** in
      that layer (there they could only step by whole art pixels, which
      reads as a staircase): they are drawn at the screen's resolution, their
      art scaled up with `.nearest`, and glide by device pixels.
    - `Ocean/OceanPalette.swift` — the Ocean's day/night cycle on the Mac's
      clock, like the Meadow's: the sun's elevation (`SunClock`) picks the
      water's three colours, the rays' colour and strength (golden at dawn
      and dusk, faint moonlight at night) and a tint the fish and predators
      are multiplied by (their colours are baked into their textures), and
      a `night` factor (0 by day … 1 at night) for the night's life;
      applied about every 30 s of wall time, never per frame, and the rays
      slant with the time of day. The place is `SWAY_LOCATION` or the city
      typed for the Meadow's weather, else fixed hours: the Ocean, like the
      Mountains, never asks Location Services and fetches nothing
      (`WeatherController.configure`).
    - `Ocean/OceanKelp.swift` — kelp and sea grass growing from the bottom
      on three layers of depth (a far forest faded behind every fish, a
      middle one among the schools, a few short clumps in front), three
      kinds (giant kelp, bull kelp, sea grass) varied in height, curve and
      colour. Each layer is drawn once into one texture; its shader sways
      rows by whole art pixels on loops of `u_t`. The mouse bends them
      like a hand through water, never as a lens: a row of springs along
      the screen per layer is dragged its way and pushed aside, then swings
      back and settles; the shader bends each plant from its foot by the
      spring under it. The water's caustics play over the plants. The CPU
      integrates those springs only while one
      moves (the theme keeps the full rate until they rest). Not faded
      under icons.
    - `Ocean/OceanBubbles.swift` — bubbles rising from the bottom on the
      kelp's three layers: trains puffed now and then from a few vents on
      the floor, and lone ones from anywhere. Bigger rises faster, each
      wobbles and swells a size near the top, and a moving mouse carries
      them along. Drawn like the fish (rings drawn once per size and layer,
      scaled up with `.nearest`, on device pixels, a sprite written only
      when its device pixel or size changes), from a pool of 90 sprites (about 60 in the water at once);
      they never ask for the full frame rate.
    - `Ocean/OceanFish.swift` — the Ocean's kinds of fish, one school per kind,
      each on its own layer of depth (back to front: anchovies, sardines,
      anthias, chromis, fusiliers): farther is smaller, slower and faded
      towards the water. Each kind is drawn from rows of characters, once per
      livery (palette) and per tilt; a climbing or diving fish shows a frame
      sheared column by column, never a rotated sprite, so its pixels stay
      square. All frames share one atlas.
    - Lanternfish (`OceanFish.lantern`, kept out of `kinds`) — the night's
      school, between the anchovies and the sardines: by day their band is
      lifted below the screen (`BoidSchool.lift`), so at dusk they rise into
      view at their own pace and sink at dawn; once all are below, they are
      neither stepped nor drawn. Their photophores (`OceanFish.glow`) are a
      child sprite per fish, additive and untinted, as bright as `night`.
      Predators never target them. They cost about a point of a core at
      night and nothing by day.
    - `Ocean/OceanJellies.swift` — four glowing jellyfish at night on three
      depths (two sizes, three colours), farther ones dimmer and slower.
      Each pulses by swapping four frames (the bell squeezes, the
      tentacles draw in): a contraction thrusts it up, then it sinks a
      little and drifts sideways; leaving the top, it comes back from
      below elsewhere. A pale halo rings each one. Additive and untinted,
      as bright as `night`; hidden and not moved by day; a moving mouse
      pushes them gently; they never ask for the full frame rate.
    - `Ocean/OceanPlankton.swift` — bioluminescent plankton at night: a
      moving mouse (in front of everything) and a passing predator (at its
      depth, from its back half, `OceanPredators.wake`) leave a trail of
      blue sparks, a dot or a brighter cross, that flare, drift with what
      stirred them and fade over a second or two. From a pool of 120
      sprites, each in the scene only while lit, additive and untinted, as bright as `night`; none by day.
      They never ask for the full frame rate: what stirs them keeps it.
    - `Ocean/BoidSchool.swift` — the Ocean's fish as boids (separation,
      alignment, cohesion), seen from the side: mostly level, wrapping
      around out of sight horizontally, kept in a band of depth. Neighbours
      come from a uniform grid rebuilt each step by counting sort into flat
      arrays (no allocation), and a fish heeds only its 7 closest; state is
      struct-of-arrays of `SIMD2<Float>`. The theme steps it at a fixed
      20 Hz whatever the frame rate and draws each fish between its last
      two steps, on a device pixel, writing a sprite only when its device
      pixel, facing or tilt frame changes. A school may start as several
      loose groups. Icon areas push fish out and lean them over or under,
      whichever side is nearer, so a school flows around instead of turning
      back. Threats (the moving mouse) frighten, and fright spreads from
      fish to fish; the mouse reaches farther the faster it goes
      (`MouseStir`), and less far on farther layers (`threatReach`); so do
      predators. `SWAY_OCEAN_BOIDS=n` sets the number of fish in
      all, shared between the kinds, to measure: a step costs about 0.3 ms
      at 300 fish and 1 ms at 1000; at the default 380 the theme idles at
      about 6% of a core (measured only over windows with no input: a
      moving mouse keeps the full frame rate).
    - `Ocean/OceanPredators.swift` — now and then (every 35–90 s) one larger
      fish (a shark, a barracuda or a trevally, each between two layers of
      depth) crosses the screen fast, homing on a fish of the nearest school
      and lunging through it; it is a moving threat to every school, reaching
      less far the more layers lie between. Drawn like the fish (same atlas,
      sheared frames, device pixels), stepped with them. While one is in the
      water the theme keeps the full frame rate (about 12–14% of a core);
      that is most of what the predators cost, about a point on average.
      `SWAY_OCEAN_PREDATOR=shark|barracuda|trevally|any` sends one within
      seconds and the next every few seconds, to check them.
    - `Mountains/MountainsTheme.swift` + `MountainsLandscape.swift` — a
      pastel mountain range in a smooth vector style, at the screen's full
      resolution. Nine ridges, from sharp far peaks (cones with straight
      sides, joined by a soft maximum) to rolling hills in front, blue to
      cyan to lilac with distance, strata following each crest, the side
      facing the sun lighter, mist at their feet and in sheets over the
      valleys, a streaked sky. One full-screen shader draws it all; the
      ridges' profiles are worked out once on the CPU into a texture one
      point a texel, one row a ridge (height in 16 bits over r and g,
      slope in b, alpha opaque: SpriteKit takes the data as premultiplied),
      so the shader only reads them. Shader functions get no uniforms:
      pass them as arguments. The mist churns (two noises drifting about
      12 points a second opposite ways), its sheets breathe and waves roll
      along their tops; it and the sky's streaks run on a clock that
      starts at random and wraps every day, at the idle frame rate. The ridges
      shift with the mouse by the square of their depth (a parallax,
      eased; full frame rate only while it moves). Crests are antialiased:
      the nearest crest passing just under a pixel is mixed over it, fading
      over one device pixel across the edge; keep that test in the ridge
      loop as selects, since a branch there costs about a millisecond a
      frame. It ignores the icons.
      The sun is a warm disc with a white heart and a glare (a corona, a
      wide bloom, faint turning rays) screened over the sky, so it never
      burns to white; a ridge in front hides it but for a glow over its
      crest.
      GPU time at 2880×1800 on an M1: about 4.4 ms a frame (the Water 3.4,
      the Ocean 3.2, the Meadow 3.0, measured the same way); the sheets of
      mist are half of it. About 4% of a core at the idle frame rate.
    - `Mountains/MountainsPalette.swift` — its day and night on the Mac's
      clock, like the Ocean's: the sun's elevation (`SunClock`) picks the
      sky, the ridges' three colours, the mist and the stars, looked at
      every 30 s. The sun rises and sets behind the far peaks; at night
      the moon crosses the sky showing its phase. The place is the one
      given for the weather (`WeatherController.configure`), never
      Location Services.
    - `Mountains/MountainsBirds.swift`, `Shared/SmoothShootingStars.swift` —
      a small flock crossing the sky by day (smooth silhouettes flapping
      by swapping textures, never the full frame rate) and a shooting star
      on clear nights (a smooth streak shared with the Aurora, full rate
      for under a second).
      `SWAY_MOUNTAINS_EVENT=birds|shootingStar` sends one at launch.
    - `Aurora/AuroraTheme.swift` + `AuroraSky.swift` — northern lights over
      a lake at night, in a smooth vector style at the screen's full
      resolution; always night, it ignores the icons. One full-screen
      shader draws it all: three curtains of aurora (a wavy lower edge,
      light rising from it in rays, green turning violet up high, each out
      over parts of the sky only), stars and a faint Milky Way, low hills
      and a shore of firs (antialiased), and below the waterline the same
      scene mirrored, broken by small waves and by the mouse's rings (up
      to six, `u_r0`…, passed as uniforms; full frame rate while one
      spreads). It moves on a clock that starts at random and wraps every
      day, at the idle frame rate. Shooting stars come from
      `SmoothShootingStars`; `SWAY_AURORA_EVENT=shootingStar` sends one at
      launch. The curtains and the firs are functions called once each,
      not loops: the loops cost about 3 ms more a frame; and the lake's
      work is skipped above the waterline, the firs' above the tallest.
      GPU time at 2880×1800 on an M1: about 6 ms a frame (5.9–7.9 with
      the aurora drawn, the Mountains 4.9 in the same session); about 4%
      of a core at the idle frame rate.
    - `ZenGarden/ZenGardenTheme.swift` + `ZenSand.swift` + `ZenStones.swift`
      — a karesansui seen from above, in a smooth vector style at the
      screen's full resolution. One full-screen shader (`ZenSand`) draws
      raked sand lit from the top left (a furrow's height and slope worked
      out from its phase, so the light needs no neighbouring samples; the
      lines wander by three scales of noise whose slopes are worked out
      with it, and are raked deeper in places; grains a device pixel
      and two scales of relief, lit with the furrows, keep it from
      looking smooth),
      rings raked around the stones, the stones in beds of moss, and the
      shade of leaves drifting over a corner on a clock that starts at
      random and wraps every day, at the idle frame rate. Each icon
      stands on a patch of grass, with no stone (the field is held above
      the stone's and its shadow's reach there); the stones are a few of
      the garden's own (an island ringed with rocks, a group of three), in
      groups left out when an icon comes near (`ZenStones.Group`), and
      rocks along the stream. Their field (the distance to the nearest stone,
      stones melted by a smooth minimum so close ones share their rings,
      and the direction away, for the light) is worked out on the CPU into
      a texture at half resolution only when the icons move.
    - `ZenGarden/ZenStream.swift` — the stream winding down the left: its
      course (a curve through shares of the screen), worked out once per
      screen into `ZenStones.Course` (the distance to the water's edge and
      the way it flows, a second texture for the shader). Its banks are
      grass in the stones' field, so the rings follow them; an icon's
      grass pushes the water back, and may cut the stream. The water is
      clear: a sandy bed with pebbles, bent by the ripples, under a net of
      light. The shader
      carries two takes of its ripples along the flow, each faded out as
      it starts over, on the idle frame rate.
    - `ZenGarden/ZenPlants.swift` + `ZenPlantArt.swift` — a pine on the
      island, clipped bushes, ferns and grasses, foliage reaching in from
      three edges (a maple, leafy rosettes). Each plant is a few branches
      (a pad of needles, a frond, a bough), each a sprite drawn once from
      many small strokes lit like the sand, its shadow baked in, all in
      one atlas. A branch swings about its foot like the Monstera's
      leaves: a breeze at the idle frame rate (a write only once it
      shows), and a damped spring away from the mouse, the only thing that
      asks for the full one; a bush only leans aside. Don't warp the
      sprites instead: it was tried and looked soft. A plant in an icon's
      way, or whose group is left out, is hidden.
    - `ZenGarden/ZenBrush.swift` — the mouse as a hand brushing through
      the grass: a push along its way and out of it, by its speed, nothing
      once it stops.
    - `ZenGarden/ZenGrass.swift` — tall grass in clumps wherever the ground
      is grass (`ZenStones.Ground`, icons' patches included): one sprite a
      tuft, from a dozen textures in one atlas, 500 at most (each
      costs about a microsecond of CPU a frame, still or not), each placed
      from its cell of the screen so it stays as it is when icons move. A
      breeze passes over them at the idle frame rate; those the mouse
      brushes swing on a spring, the only ones stepped, at the full frame
      rate until they settle (under 2 s).
    - `ZenGarden/ZenRake.swift` — the groove the mouse rakes: its path
      stamped into a coarse texture (4 points a texel: nearness to the path),
      uploaded only when it changes; the shader draws the rake's tines as
      lines of equal nearness. A groove fills in over 45 s by sinking (its
      nearness drops evenly, so it narrows until it closes), written four
      times a second, and strokes meet by the greater nearness: keep the
      nearness free of jumps between texels, which show as stray broken
      lines. Only
      raking, and plants still swinging, keep the full frame rate.
    - `ZenGarden/ZenLeaves.swift` — a maple leaf now and then (every
      40–110 s), falling seen from above: shrinking as it falls away from
      the eye, spinning and swaying, its shadow closing in; it lies a
      minute or two and fades. A moving mouse brushes a lying leaf along;
      one on the stream drifts away with it, at the idle frame rate.
      A falling or sliding leaf keeps the full frame rate.
      `SWAY_ZEN_EVENT=leaf` drops one at launch; `SWAY_TIME` fixes the
      leaves' seed.
      GPU time at 2880×1800 on an M1: about 7.5 ms a frame (the Mountains
      5.3 in the same session), 9.3 with 48 icons, for their tall grass;
      about 6% of a core at the idle frame rate, some 15% while the mouse
      moves. The garden takes about 0.4 s to draw when the theme starts,
      and 30 ms each time the icons move.

To add a theme: a folder in `Sources/SwayEngine/Themes/`, a class conforming
to `Theme`, a case in `ThemeKind`; move a piece to `Shared/` once a second
theme needs it. Keep its per-frame work as cheap as the dots (skip node
writes that would not show) and report activity honestly so the frame rate
can drop.
- `Sources/SwayCam/` — SwayCam, not released: a menu bar app that films
  you, cuts you out over a theme and feeds that to the Sway Camera, a
  virtual camera FaceTime, Zoom or Meet can pick (#39, #41). Each camera
  frame drives one step: Vision's person segmentation on the capture queue
  (`CameraPipeline`; the next frame is segmented while the main thread draws
  the last, and frames are dropped while either is busy; what changed in
  the mask is the person's motion, handed to the theme as the pointer, and
  the cells of a 16×9 grid the person mostly covers are their silhouette,
  handed to the theme as person areas: `Theme.setPersonAreas`, which what
  moves keeps out of like the icon areas, and around which nothing is laid
  out; Show Person Areas outlines them), the theme rendered off screen by
  `SKRenderer` into a Metal texture at 1280×720 points, 2×
  (`ThemeRenderer`), the person laid over it by Core Image into a 1280×720
  pixel buffer, **not mirrored**, as a real camera's (the apps mirror their
  own preview, and so does SwayCam's) (`Compositor`), enqueued into the
  camera's sink stream through CoreMediaIO (`VirtualCamera`).
  - It films only while an app uses the Sway Camera (the extension's
    custom device property `sinu`, which `VirtualCamera` listens to) or the
    preview window is open; otherwise the camera is off and SwayCam and
    the extension use no CPU. Never read the camera's source stream from
    SwayCam: it would count as an app using it. The Sway Camera is left
    out of the cameras SwayCam films with.
  - `ExtensionInstaller` installs the extension at each launch
    (`OSSystemExtensionRequest`, replacing an older build); macOS only does
    so for an app in `/Applications`, and the user allows it once in
    System Settings › General › Login Items & Extensions › Camera
    Extensions. `systemextensionsctl list` shows its state.
  - The Cut-Out menu picks the segmentation's quality (`camQuality`):
    measured on a MacBook Air during a FaceTime call, Fast keeps a steady
    30 fps at about 37% of a core (segment 10 ms, render 5, composite 2);
    Balanced draws a cleaner edge but takes 40 ms, so 23–27 fps at about
    70%. `SWAY_CAM_QUALITY=fast|balanced` overrides it.
  - While filming, each second's fps, step times and process CPU (not the
    GPU, nor the system's camera and Vision daemons) go to the preview's
    title, the menu bar item's tooltip and the log: `log stream --level
    info --predicate 'subsystem == "io.github.trigopi.sway.cam"'`.
  - The wallpaper's weather and location are not there: the Meadow and the
    Ocean run on their defaults and fixed hours.
- `Sources/SwayCamExtension/` — the camera extension (CoreMediaIO,
  `.systemextension`, sandboxed): one device, Sway Camera, with a sink
  stream SwayCam feeds and a source stream the apps read, 1280×720 BGRA.
  The source runs on its own 30 Hz clock, repeating the last frame while
  the next is late, and shows a placeholder after a second without one.
  It only forwards frames: all the work is SwayCam's. Its device
  identifier is shared with `VirtualCamera.deviceID`.
- `SwayCam.xcodeproj` — builds `SwayCam.app` with the extension in
  `Contents/Library/SystemExtensions`, from the same folders (synchronized
  groups), taking `SwayEngine` from the package. The app target sets
  `SWIFT_PACKAGE_NAME = sway`, the package's name, so the engine's
  `package` API is visible to it. Automatic signing, Apple Development,
  team `ZC7389KBT4`; bundle identifiers `io.github.trigopi.sway.cam` and
  `….cam.extension` (the extension's must start with the app's, and its
  Mach service name with its app group). Ad-hoc signing does not load an
  extension.
- `Resources/Info.plist` — bundle metadata, the `.sway` type and the **version**.
- `Resources/Sway.entitlements` — what the hardened runtime lets Sway do
  (Apple Events, location); a new protected resource needs its entitlement
  here, or macOS refuses it without asking the user.
- `Resources/WebThemes/` — the web themes Sway ships (Image, Shader, Dots),
  copied into the app by `build-app.sh` with `THEMES.md`.
- `Resources/SwayCam/`, `Resources/SwayCamExtension/` — the Info.plist and
  entitlements of SwayCam (camera, system extension install) and of its
  extension (sandbox, app group, `CMIOExtensionMachServiceName`).
- `Resources/Icon/` — `logo.png` (source artwork) and the generated `AppIcon.icns`.
- `scripts/build-app.sh` — builds the universal `build/Sway.app` and
  `build/Sway-<version>.zip`.
- `scripts/build-cam.sh` — builds SwayCam with `xcodebuild` (it may
  register this Mac and the identifiers with the team) and installs it in
  `/Applications`. Each build gets a new `CFBundleVersion`, so the
  extension is replaced; an extension replaced while still waiting for the
  user's approval may need approving again. `build-app.sh` compiles SwayCam
  and its extension too, unsigned (it builds the whole package), so CI
  catches them breaking; CI does not build the Xcode project, which needs
  signing.
- `scripts/make-icon.swift` — regenerates `AppIcon.icns` from `logo.png`.

## Build and check

```sh
./scripts/build-app.sh   # the real check; CI runs exactly this
open build/Sway.app
```

There are no tests. A change is verified by a clean build (`rm -rf build`
first, so a stale app can't hide a failure) and by running the app.

- Build each architecture with its own `--triple` and `--scratch-path`, then
  `lipo` them, as the script does. A single `swift build --arch arm64 --arch
  x86_64` goes through xcbuild, which in Xcode 16 (the CI runner, `macos-15`)
  rejects `swiftLanguageMode`.
- Keep `.swiftLanguageMode(.v5)` in `Package.swift` unless the code is migrated
  to Swift 6 strict concurrency.
- After changing `logo.png`, run `swift scripts/make-icon.swift` from the repo
  root and commit both files.

## Coordinates

Three systems meet here; mixing them up misplaces the icon areas.

- Finder reports icon centres in points with the origin at the **top-left** of
  the primary screen. `DesktopIconTracker` converts them to global Cocoa
  coordinates (origin **bottom-left** of the primary screen).
- Each `WallpaperScene` works in its own screen's coordinates, origin at that
  screen's bottom-left. `DesktopWindow.updateIcons` does the conversion.
- The menu bar item can outline icon areas, to check alignment by eye.

## Performance

CPU use matters: this runs all day behind everything. It was brought from
~30% to ~9% of one core; don't regress it.

- The scene runs at full rate only while something reacts (mouse moving, dots
  disturbed) and drops to a low rate when the dots only drift.
- Node writes are skipped when the change would not show (under half a pixel).
- Rendering stops when the desktop is fully hidden. To measure CPU with the
  desktop covered, launch with `SWAY_IGNORE_OCCLUSION=1`.

Measure before and after a change that touches the frame loop.

## Workflow

GitHub flow on https://github.com/TrigoPI/sway:

- Open an issue first; the branch is named `<issue>-<short-name>` (for example
  `3-app-icon`), and lands on `main` through a pull request that says
  `Closes #<issue>`. One logical step per commit.
- Never push to `main` directly and never merge a pull request yourself.

## Versioning and releases

- The version is `CFBundleShortVersionString` in `Resources/Info.plist`,
  semver: patch for fixes, minor for features, major for breaking changes.
  Bump it in the pull request, as its own commit, only when the change should
  ship. Docs, CI and other changes users don't get leave it alone.
- `.github/workflows/release.yml`: every push to `main` publishes
  `build/Sway-<version>.zip` as release `v<version>`, unless that release
  already exists. Pushes that only touch Markdown files don't run it at all.
- `.github/workflows/check.yml` builds every pull request to `main` and warns
  when the version is already released (merging would publish nothing).
- Releases are signed with a Developer ID and notarized by `build-app.sh`,
  from the repository secrets listed in README.md; without them the release
  workflow fails rather than publish an unsigned app. Local builds and pull
  requests are ad-hoc signed, with the same hardened runtime. Package with
  `ditto -c -k --keepParent` so the zip keeps the signature.
