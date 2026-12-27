# Squint

Softens the glare when a bright window takes over your screen. Switch from a dark editor to a white web page, PDF or Finder window and Squint turns the display down within half a second, then brings it back up once the screen is dark again.

<img src="docs/demo.gif" width="600" alt="A white page replaces a dark editor and softens to grey a moment later, then the dark editor comes back at full brightness">

This is an animation, because screen recordings don't show the dimming.

<img src="docs/panel.png" width="300" alt="Squint's settings, with a slider for how bright a white screen may get">

[Download for macOS 15 or later](https://apps.aryamanchandra.com/squint), for Apple silicon and Intel.

The first time you open it, click **Allow Screen Recording** and switch Squint on in System Settings. It starts by itself, or after reopening if macOS asks for that. From then on it lives in the menu bar. If the menu bar is too full to show it, open Squint again to see its settings.

## How it works

- **It only acts on bright screens.** Choose how bright a white screen may get, 40% to start with. Screens darker than that aren't changed.
- **It works in every app,** because it looks at the whole screen. Each display is handled separately.
- **It only runs in Dark Mode** unless you choose otherwise, so it stays out of the way during the day.
- **Screenshots and recordings keep their normal colors.** So does your brightness setting, which isn't touched.
- **It gives way to apps like f.lux.** If another app keeps changing the screen's colors, Squint pauses until the bright screen is gone.

## Privacy

macOS asks you to allow Squint to record the screen, since that's the only way to see how bright it is. About four times a second it takes a 64-pixel-wide picture, averages it into one number and throws it away. Nothing is saved, and it has no network code. macOS shows a small purple dot in the menu bar meanwhile, and may ask you now and then whether to keep allowing it.

## Limits

- It reacts to a bright screen rather than predicting it, so you'll see a brief flash before it softens.
- It goes by the whole display's average. A small white window on a dark desktop isn't softened.
- The whole display gets darker, including any dark windows next to the bright one.
- Displays that don't let apps change their colors can't be dimmed.
- Switch it off for work where colors have to be exact.

## Build

Needs Xcode's command line tools. There are no dependencies.

```bash
./build.sh install   # build, copy to /Applications and open
./build.sh           # build only
build/Squint.app/Contents/MacOS/Squint --selftest   # covers the main display and flashes it white for about 15 seconds
```

`./release.sh` makes the installer. `./release.sh --notarize` makes the one to share, using the developer account you're signed in to in Xcode.

`Dimmer.swift` measures and dims, `App.swift` is the menu bar app, and `SelfTest.swift` has the tests.

## Licence

[MIT](LICENSE)
