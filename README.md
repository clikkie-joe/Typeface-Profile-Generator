<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Typeface Profile Generator">
</p>

# Typeface Profile Generator

**Install custom fonts on your iPhone, iPad, or Apple Vision Pro — right from your Mac.**

Typeface Profile Generator turns your font files into ready-to-install `.mobileconfig` profiles in seconds. It works completely offline, with no account or internet connection required.

## Download & Install

1. Download **`Typeface Profile Generator 1.032.dmg`** from the **[Releases](https://github.com/clikkie-joe/Typeface-Profile-Generator/releases)** page.
2. Open the `.dmg` and drag **Typeface Profile Generator** into your **Applications** folder.
3. **First launch:** Because this app is distributed independently outside the Mac App Store, macOS may show *"Apple could not verify…"*. Click **Done**, open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.

*Requires macOS 13 (Ventura) or later. Works on both Apple Silicon and Intel Macs.*

## How to Use

1. **Add your fonts:** Drag and drop `.ttf`, `.otf`, `.ttc`, `.otc` files, folders, `.zip` archives, or existing `.mobileconfig` files into the window — or click **Choose from Font Book** to pick fonts already installed on your Mac.
2. **Customize (optional):** Edit the profile name, description, organization, or split large font families into smaller profiles.
3. **Send to your device:** Click **Share / AirDrop** (or **Share / AirDrop All** for multiple profiles) to send them directly to your iPhone, iPad, or Vision Pro, then install them in **Settings → General → VPN & Device Management**.

## Features

- **Supports common font formats:** `.ttf`, `.otf`, `.ttc`, `.otc` files, folders, `.zip` archives, and existing `.mobileconfig` files.
- **Choose from Font Book:** Search and select user-installed fonts on your Mac with live font previews.
- **Smart file handling:** Automatically splits `.ttc` / `.otc` collections, skips unsupported variable or broken fonts with clear messages, and lets you resolve duplicates or replace already-loaded fonts.
- **Extract original fonts:** Extract font files back out of `.mobileconfig` profiles or split `.ttc` / `.otc` collections.
- **Built for AirDrop:** **Share / AirDrop All** steps through multiple profiles one at a time so iOS, iPadOS, and visionOS install them without errors.

## For Developers

<details>
<summary>Building from Source</summary>

Requires macOS 13+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
chmod +x build.sh
./build.sh
```

This compiles the universal `Typeface Profile Generator.app` bundle (`arm64` + `x86_64`) and ad-hoc signs it.

</details>

## License

- App source code: **MIT License** ([LICENSE](LICENSE))
- Bundled UI fonts (*Red Hat Text* and *Inter*): **SIL Open Font License 1.1** ([THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md))
