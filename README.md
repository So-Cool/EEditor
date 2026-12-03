[![Test][test-badge]][test-workflow]

# <img alt="EEditor icon" src="EEditor/Assets.xcassets/AppIcon.appiconset/icon_512x512.png" style="height: 64px; clip-path: inset(7.5px 7.5px); margin: -7.5px -7.5px;"> EEditor <img alt="EEditor icon" src="EEditor/Assets.xcassets/AppIcon.appiconset/icon_512x512.png" style="height: 64px; clip-path: inset(7.5px 7.5px); margin: -7.5px -7.5px;">

> Native MacOS save-game editor for the Infinity Engine Enhanced Editions:
> *Baldur's Gate* (with *Siege of Dragonspear*), *Baldur's Gate II*,
> *Icewind Dale* and *Planescape: Torment*.

![EEditor screenshot](docs/app.png)

> [!WARNING]
> **EEditor is experimental.**
>
> Every effort has been made to keep it from corrupting game data:
> it never overwrites a save and only writes edited copies.
> But it may still get something wrong so back up your saves before using it.

## Features

### App usability

- **Your games:**
  finds GOG, Steam, Beamdog and Mac App Store copies and their saves, and
  shows the game's text in the language you play in.
- **Saving:**
  every edit can be undone;
  Save as Copy writes a new "(edit N)" save next to the original,
  which is never changed.

### Save-game editing

- **Party:**
  abilities, hit points, experience, THAC0, armour class, saving throws,
  alignment, sex and names, with the values the game derives from items and
  spells shown beside them.
- **Appearance:**
  colours, animation, portraits, voice and your own biography,
  with the character drawn as the inventory screen and the game map show it
  (and exported as PNG or GIF).
- **Inventory:**
  every slot, bags and cases, charges and flags, the weapon in use.
- **Spells:**
  known and memorised spells, high-level abilities, sequencers and contingencies.
- **Skills:**
  thief skills, resistances and weapon proficiencies.
- **Effects.**

- **Journal.**
- **Variables.**

## Installation

> [!WARNING]
> **App signing and quarantine.**
>
> EEditor is signed ad hoc but not notarized by Apple so upon first launch
> MacOS says that it cannot check it for malicious software.
> Either:
>
> - open it once, then go to **System Settings › Privacy & Security**,
>   scroll down and click **Open Anyway** next to the message about EEditor; or
> - remove the quarantine attribute in Terminal to let Gatekeeper open the app:
>
>   ```sh
>   xattr -dr com.apple.quarantine /Applications/EEditor.app
>   ```
>
> Homebrew removes the quarantine attribute after installing the app,
> so MacOS opens it without the warning.

### Manual

Download the zip from the [releases page][release] and install `EEditor.app`
by moving it to the Applications folder.

### Brew

```sh
brew tap So-Cool/tap
brew install --cask eeditor
```

EEditor needs MacOS 14 (Sonoma) or later and a copy of the game whose saves
you edit (GOG, Steam or Beamdog);
it reads names, items and pictures from the game's own files.

## Development

EEditor is a SwiftUI app (`EEditor/`) on top of a Swift package
(`Packages/EEditorCore`) that reads and writes the save formats.
It needs Xcode 16.4 or later and [XcodeGen][xcodegen] (`brew install xcodegen`);
the Xcode project is generated from `project.yml` and isn't committed.

```sh
xcodegen generate                   # after changing project.yml or adding files
xcodebuild \
  -project EEditor.xcodeproj \
  -scheme EEditor \
  -destination 'platform=macOS' \
  build
swift test --package-path Packages/EEditorCore
```

The tests run on the saves stored in the `Saves` directory under
`Packages/EEditorCore/Tests/EEditorCoreTests/Fixtures`
([see the `README.md` therein][saves-readme] for more details).
Tests that need a game's own files skip unless its install folder is given,
e.g., `EEDITOR_BGEE_DIR="/Applications/Baldur's Gate Enhanced Edition"`;
the variables are:
`EEDITOR_BGEE_DIR`, `EEDITOR_BG2EE_DIR`, `EEDITOR_IWDEE_DIR` and
`EEDITOR_PSTEE_DIR`.

Scripts:

- `scripts/release.sh` runs the tests,
  builds a universal ad-hoc signed app and
  zips it into `dist/EEditor-<version>.zip`.
- `scripts/sync-strings.sh` adds new interface text to the String Catalogs
  (command-line builds don't).

GitHub Actions:

- `test.yml` runs the tests and builds the app
  on pushes to `master` and `dev` as well as on pull requests.
- `release.yml` runs on a `v*` tag:
  it builds the zip with `scripts/release.sh`,
  publishes it as a GitHub release and
  updates the version and checksum of the EEditor Homebrew cask in
  [So-Cool/homebrew-tap][tap]
  (with the `TAP_GITHUB_TOKEN` GitHub Action secret).

To release, set `MARKETING_VERSION` (`x.y`) and `CURRENT_PROJECT_VERSION` in
`project.yml`, commit, then tag that commit `v<x.y>` and push the tag;
the release stops if the tag and `project.yml` disagree.

## Credits, similar projects and licence

EEditor exists thanks to the
[**Infinity Engine Structures Description Project (IESDP)**][iesdp]
maintained by the [Gibberlings3][g3] community.
Every format EEditor reads and writes was implemented from it;
EEditor shows its effect-opcode names.

EEditor is a native MacOS app released under the
[GNU General Public License v3.0](LICENSE).
Similar apps exist for Windows:

- [Shadow Keeper][shadow-keeper] is the original Baldur's Gate and Icewind Dale
  save editor by Aaron O'Neil (2000), and
- [EE Keeper][ee-keeper] is the Enhanced Editions' save editor built from it
  by Marshall Mattingly, Troodon80 and contributors.

[test-badge]: https://github.com/So-Cool/EEditor/actions/workflows/test.yml/badge.svg
[test-workflow]: https://github.com/So-Cool/EEditor/actions/workflows/test.yml

[release]: https://github.com/So-Cool/EEditor/releases

[xcodegen]: https://github.com/yonaskolb/XcodeGen
[saves-readme]: Packages/EEditorCore/Tests/EEditorCoreTests/Fixtures/README.md#real-game-saves-saves
[tap]: https://github.com/So-Cool/homebrew-tap

[iesdp]: https://gibberlings3.github.io/iesdp/
[g3]: https://www.gibberlings3.net/
[ee-keeper]: https://sourceforge.net/projects/eekeeper/
[shadow-keeper]: https://sourceforge.net/p/eekeeper/shadowkeeper/
