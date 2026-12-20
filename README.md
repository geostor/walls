# Walls

A small macOS app for finding and setting wallpapers.

- **Explore**: browse topics by genre, or hit *Surprise me*.
- **Search**: any keyword, via [Wallhaven](https://wallhaven.cc) (SFW only, desktop-shaped, 1440p and up).
- **Photos / Map**: drop a pin anywhere and get geotagged, freely licensed photos taken there, from [Wikimedia Commons](https://commons.wikimedia.org).
- **Downloaded**: only the wallpaper you pick is downloaded, to `~/Pictures/Walls`, with a `library.json` that records credit, license and location for each.

No accounts, no API keys, no subscription.

## Install

1. Download `Walls.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move `Walls.app` to `/Applications` (or `~/Applications`).
3. The app is not notarized, so macOS will block the first launch. Either right-click it and choose **Open**, or run:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Walls.app
   ```

Requires macOS 15 or later on Apple Silicon.

## Build from source

Needs the Xcode command line tools (`xcode-select --install`).

```sh
./build.sh          # builds build/Walls.app and installs it to ~/Applications
./build.sh --zip    # also writes dist/Walls.zip for a release
```

It is one file, `main.swift`, compiled with `swiftc`. No Xcode project, no dependencies.

## Credits

Photos belong to their authors and keep their original licenses; Walls shows the credit and license for each one. Thanks to Wikimedia Commons, Wikidata and Wallhaven for their public APIs.

## License

MIT
