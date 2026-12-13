<p align="center"><img src="Resources/MenuFoldIcon.png" width="128" alt="MenuFold icon"></p>

# MenuFold

A tiny macOS menu bar app that hides menu bar icons you don't need to see all the time.

[Русский](README_RU.md)

- No Screen Recording or Accessibility permissions: MenuFold never touches other apps' icons.
- Built for macOS 27 (works around the macOS 27 change that drops status items wider than half the screen).
- One arrow to show/hide, optional auto-hide, launch at login.
- English and Russian interface (follows the system language, can be changed in the menu).

## How it works

MenuFold adds two items to the menu bar: an arrow and a thin divider to its left.
Hold **Cmd** and drag the icons you want to hide to the **left of the divider**.
Clicking the arrow stretches the divider to 45% of the narrowest screen width,
pushing those icons off the menu bar. Clicking it again brings them back.

On a screen 2000 points wide or more, one divider is not enough, so MenuFold adds a
second one. macOS places it at the far left: Cmd-drag it once right next to the left of
the first divider. Until it is there, MenuFold reminds you when you hide the icons.

- Left click on the arrow: hide / show.
- Click on the divider: hide.
- Right click (or Ctrl/Option click) on the arrow: auto-hide delay, launch at login, language, help, quit.
- Opening MenuFold again (Spotlight, Finder) always shows the icons.
- Quitting MenuFold restores all icons.

Control Center items (clock, battery, Wi‑Fi) always stay on the right and cannot be hidden this way.

## Requirements

- macOS 27 or newer
- Xcode 27 / Swift 6.2 to build

## Build

```bash
./scripts/build-app.sh            # builds build/MenuFold.app
./scripts/build-app.sh --install  # also installs to /Applications
```

The app is signed ad hoc by default. Set `MENUFOLD_SIGN_IDENTITY` to sign with your own identity.

## License

MIT
