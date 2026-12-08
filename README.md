# Birkin

A 3D Birkin that floats on your Mac desktop. Toss files in it.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/isabellereks/birkin-widget/main/install.sh | bash
```

macOS 13 Ventura or later. It updates itself from then on.

**Windows (beta):** download `Birkin-Setup.exe` from the latest [Windows pre-release](https://github.com/isabellereks/birkin-widget/releases) and run it. A simpler version: no keychains or dust bag yet.

## Use

- **Click** to take it out of the dust bag, then to open and close it
- **Drag files** onto it to put them in
- **Drag or throw** it around
- **Scroll** or use the **arrow keys** to turn it
- **Pinch** or ⌥-scroll to resize
- **Double-click** or **right-click** for colours, leathers, hardware and settings
- **Double-click a colour** to tune its hue and intensity
- **Duplicate** in settings to add another bag, each with its own look and files

Files go to `~/Library/Application Support/Birkin/Bag`. "Empty Bag" puts them back.

## FAQ

<details>
<summary><b>How do I install it if I've never coded?</b></summary>

1. Open **Terminal**: press <kbd>⌘</kbd> <kbd>Space</kbd>, type `Terminal`, press <kbd>Return</kbd>.
2. Copy the line under **Install** above, paste it into Terminal and press <kbd>Return</kbd>.
3. Wait for it to say "Installed". The bag appears on your desktop and a little bag icon appears in your menu bar.

That's it. You can close Terminal.
</details>

<details>
<summary><b>Where did the bag go?</b></summary>

Click the little bag in your menu bar, then **Bring here**. If your menu bar is too full to show the icon, right-click anywhere on the bag instead.
</details>

<details>
<summary><b>How do I change the colour, leather, bag or keychain?</b></summary>

Double-click or right-click the bag (or click the menu bar icon). Pick a bag, keychain, colour, leather, hardware and stitching. Double-click a colour to fine-tune it.
</details>

<details>
<summary><b>Are my files safe in the bag?</b></summary>

Yes. Dropped files are moved into a folder on your Mac (`~/Library/Application Support/Birkin/Bag`), nothing is uploaded. **Empty bag** puts every file back where it came from.
</details>

<details>
<summary><b>How do I make it start when I turn on my Mac?</b></summary>

Open the settings (double-click the bag) and turn on **Open at login**.
</details>

<details>
<summary><b>How do I update it?</b></summary>

It updates itself. To check now, open the settings and click **Check for Updates**. Updates are signed, so it only ever installs real Birkin releases.
</details>

<details>
<summary><b>How do I quit or uninstall it?</b></summary>

Open the settings and click **Quit**. To uninstall, quit it, then drag **Birkin** from your Applications folder to the Bin. Empty the bag first if there's anything in it.
</details>

<details>
<summary><b>"Birkin can't be opened" or it won't launch</b></summary>

Run the install line again; it replaces the app with a fresh copy. Still stuck? [Open an issue](https://github.com/isabellereks/birkin-widget/issues).
</details>

<details>
<summary><b>How do I use it on Windows?</b></summary>

1. Open [Releases](https://github.com/isabellereks/birkin-widget/releases) and find the newest one marked **Pre-release** that says **Windows**.
2. Download **Birkin-Setup-….exe** and open it.
3. It isn't signed yet, so Windows may say it protected your PC. Click **More info**, then **Run anyway**.

The bag appears near the bottom right of your screen. Drag it around, drop files on it, and double-click it to open the folder they're kept in. Right-click it, or click its icon by the clock, to change the bag, colour, leather and hardware or to take files out.

It's a beta, so please [open an issue](https://github.com/isabellereks/birkin-widget/issues) if anything looks or works wrong. Say which Windows version you're on and add a screenshot if you can.
</details>

## Build

```sh
./scripts/build-app.sh
```

Windows version (needs Node and Rust): `cd windows && npm install && npx tauri build`. The bags are exported from the Mac app with `windows/scripts/export-models.sh`.

## License

MIT
