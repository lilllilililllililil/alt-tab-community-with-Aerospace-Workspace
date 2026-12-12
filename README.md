# AltTab with AeroSpace workspaces

A personal fork of [AltTab](https://github.com/lwouis/alt-tab-macos), by way of [alt-tab-community](https://github.com/TroopJostle/alt-tab-community).
It shows each [AeroSpace](https://github.com/nikitabobko/AeroSpace) workspace as one card.

- Workspace 1 behaves like plain macOS: each window is its own card.
- Workspaces 2–5 get one card each, showing their windows side by side. Choosing the card switches to the workspace.
- Turn it on in Settings → General → "Group AeroSpace workspaces 2–5". The card style, the gap between windows and the card icon are set there too.

The module lives in `src/reborn-modules/AeroSpaceWorkspaceCards/`.

## Build

Needs Xcode, and AeroSpace at `/opt/homebrew/bin/aerospace`.

```sh
xcodebuild -project alt-tab-macos.xcodeproj -scheme Release -configuration Release \
  -derivedDataPath DerivedData CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=""
```

The app is built to `DerivedData/Build/Products/Release/AltTab.app`.

## License

GPL-3.0, see [LICENCE.md](LICENCE.md).
