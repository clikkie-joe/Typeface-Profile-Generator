# Typeface Profile Generator

A macOS (13+) universal app that creates `.mobileconfig` font profiles for iOS, iPadOS, and visionOS.

Completely offline, self-contained, and zero external dependencies.

## Features

- **Wide Format Support:** Drop `.ttf`, `.otf`, `.ttc`, `.otc`, folders, `.zip` archives, or existing `.mobileconfig` files (both unsigned and cryptographically signed).
- **Automatic Collection Splitting:** Splits `.ttc` and `.otc` font collections into individual static fonts automatically.
- **CoreText Validation:** Validates fonts upfront with macOS CoreText to skip corrupted or variable fonts (`fvar`) with clear reasons.
- **Choose from Font Book:** Browse user-installed fonts on your Mac with search, live typeface previews, Shift-click range selection, and clear `Variable font` / `Already added` states.
- **Duplicate & Replace Handling:** Prompts you to choose which file to keep when different files share a PostScript name, and offers a scrollable **Replace / Keep Existing** dialog when re-dropping already-loaded fonts.
- **Flexible Profile Splitting:** Export as a single profile, **Split Upright / Italic**, or **Split by Max Size** (`100`–`300 MiB`, default `200 MiB`).
- **Save, Share & AirDrop:** Save profiles individually or all at once (`Save All`), extract original/split font files (`Extract Font(s)`), and step through multiple profiles one at a time via **`Share / AirDrop All`** so iOS, iPadOS, and visionOS can install them without errors.
- **Interface Customization:** Toggle **System / Light / Dark** appearance, switch between **Red Hat Text** and **Inter**, and adjust text scale (`85%`–`125%`).

## Installation

1. Download **`Typeface Profile Generator 1.032.dmg`** from the [Releases](https://github.com/clikkie-joe/Typeface-Profile-Generator/releases) page.
2. Open the `.dmg` and drag **Typeface Profile Generator** into **Applications**.
3. **First launch:** Because the app is ad-hoc signed and not notarized with a paid Apple Developer account, macOS may show *"Apple could not verify…"*. Click **Done**, open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.

## Requirements

- macOS 13.0 (Ventura) or later (Universal binary for Apple Silicon & Intel)

## Building from Source

Requires macOS 13+ with Xcode Command Line Tools (`xcode-select --install`):

```bash
chmod +x build.sh
./build.sh
```

This builds the universal `Typeface Profile Generator.app` bundle (`arm64` + `x86_64`) and ad-hoc signs it.

## License

- Application code: **MIT License** — see [LICENSE](LICENSE).
- Bundled UI typefaces (`Red Hat Text` and `Inter`): **SIL Open Font License 1.1** — see [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
