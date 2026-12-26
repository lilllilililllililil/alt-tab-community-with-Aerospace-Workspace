# AltTab with AeroSpace workspaces

A window switcher for macOS that shows each [AeroSpace](https://github.com/nikitabobko/AeroSpace) workspace as one card.

![The switcher with a workspace card, a stack of windows and a private app](docs/switcher.svg)

This is a personal fork of [AltTab](https://github.com/lwouis/alt-tab-macos), based on [alt-tab-community](https://github.com/TroopJostle/alt-tab-community). It keeps what they do and adds:

- **Workspace cards.** Workspaces 2–5 get one card each. Choose the card to go to the workspace. Workspace 1 stays as it is: every window has its own card.
- **Stacks.** The windows of the apps you pick share one card, the last used on top. A dialog can share a card with its window too.
- **Private apps.** AltTab takes no pictures of the apps you pick and shows their icon instead. Passwords is one of them from the start.
- **Looks.** Your own accent color, and borders or shadows around windows, for the light and the dark theme. Exact sizes too.

You find these in **Settings → Extras**, and the rules for single apps in **Settings → Exceptions**. Workspace cards need AeroSpace; everything else works without it.

## Before you try it

- There is no ready-made download: you build it yourself with Xcode.
- It is made for one person's setup and used on macOS 15. Other versions are not tested.
- It doesn't update itself.

If you just want a great window switcher, get the original [AltTab](https://alt-tab.app).

## Build

```sh
xcodebuild -project alt-tab-macos.xcodeproj -scheme Release -derivedDataPath DerivedData \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=""
```

The app appears in `DerivedData/Build/Products/Release`.

## License

[GPL-3.0](LICENCE.md), like AltTab. Thanks to its [authors](docs/contributors.md).
