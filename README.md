<p align="center">
  <img src="docs/icon.png" alt="Dockfold icon" width="128" height="128">
</p>

<h1 align="center">Dockfold</h1>

<p align="center">Group several apps under a single icon in the macOS Dock.</p>

Click the Dockfold icon and a panel opens above it with your apps in a grid. Organise them into groups, open one app or all of them at once, and keep your Dock tidy.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
    <img src="docs/panel-light.png" alt="The Dockfold panel with apps in a grid and groups listed below" width="578">
  </picture>
</p>

## Features

- **One Dock icon, many apps.** A panel with your apps' icons and names opens right above the Dock icon.
- **Groups.** Put apps into named groups. Groups appear as a list under the apps; click one to see its apps.
- **Open All.** Launch every app at the current level (top level or a group) in one click.
- **Drag and drop.** Drop apps from Finder onto the Dock icon or into Settings, and drag apps between groups.
- **Right-click menu.** The Dock icon's context menu lists your apps and groups.
- **Light and dark mode.** Follows the system appearance.
- **Open at login** (optional).
- Works with the Dock at the bottom, left or right of the screen.

## Requirements

- macOS 14 Sonoma or later
- Apple silicon or Intel Mac

## Install

1. Download [**Dockfold.dmg**](../../releases/latest/download/Dockfold.dmg) (or [Dockfold.zip](../../releases/latest/download/Dockfold.zip)) from the latest [release](../../releases/latest).
2. Open the DMG and drag **Dockfold** onto **Applications**.
3. Open Dockfold. The first time, Settings opens so you can add your apps.
4. Drag Dockfold from Applications to your Dock (or right-click its Dock icon → **Options → Keep in Dock**).

### "Dockfold can't be opened" / unidentified developer

Dockfold is not notarized by Apple, so macOS blocks it the first time you open a downloaded copy. To allow it:

- Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the Dockfold message, then confirm.

Or, from Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Dockfold.app
```

## Usage

- **Click** the Dockfold icon in the Dock to open the panel. Click an app to open it.
- **Click a group** to see its apps; use **‹** to go back.
- **Open All** opens every app at the current level.
- The **settings icon** in the panel header (or **⌘,**) opens Settings, where you can:
  - **Add app**: add apps to the top level.
  - **New group**: create a group, then click its name to rename it.
  - Hover a group to add apps to it (**+**) or delete it (**✕**).
  - Drag apps to reorder them or move them into a group.
- Press **Esc** or click anywhere else to close the panel.

<p align="center">
  <img src="docs/settings.png" alt="Dockfold Settings with apps and an expanded group" width="596">
</p>

## Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`). No Xcode project is needed.

```bash
./build.sh          # builds build/Dockfold.app for this Mac
./package.sh        # builds a universal app and creates dist/Dockfold.dmg and dist/Dockfold.zip
```

The version number is set at the top of `build.sh` (`VERSION` and `BUILD`).

## Project structure

| File | What it is |
| --- | --- |
| `main.swift` | The whole app (AppKit + SwiftUI) |
| `build.sh` | Compiles the app and assembles the `.app` bundle |
| `package.sh` | Builds a universal app and packages the DMG, ZIP and checksums into `dist/` |
| `docs/` | App icon and screenshots used in this README |

## License

[MIT](LICENSE) © Untopic.com
