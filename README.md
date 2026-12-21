# Sentei Photos

A simple, fast way to clean up your iPhone's photos: swipe right to keep one, left to mark it, and delete the marked ones together. No account, no ads, no tracking, no limits.

Sentei is 剪定, pruning, and it sounds the same as 選定, choosing.

## Features

- Your photos and videos by month, with how far each month's review is
- Collections: recent photos, favorites, screenshots, videos, long videos, Live Photos, portraits, and the photos in no album
- Similar photos: bursts and retakes, found on the iPhone with Vision and shown together
- Your albums, ordered by how you use them; add a photo with one tap, or take it out
- Swipe right to keep, left to mark, up to leave it for later; undo anything
- Pinch or double tap to look closer; videos, Live Photos and GIFs play as in Photos
- The marked ones together before deleting: nothing is deleted until you confirm
- Lock with Face ID, Touch ID or your passcode
- 9 languages, dark mode, and the iPhone Duo's column

[Privacy policy](PRIVACY.md): no data is collected; your photos never leave your iPhone.

## How it is built

- **Rust** for the data and the logic: `core/` stores each decision in a small binary file of fixed-size records, with no runtime dependencies; `ffi/` is what the app sees.
- **SwiftUI** for the interface and **PhotoKit** for the photos, with Apple's own components (`ios/`).
- **[UniFFI](https://github.com/mozilla/uniffi-rs)** generates the Swift side of the Rust code.
- **GitHub Actions** builds it on macOS, signs it and uploads it to TestFlight (`.github/workflows/ios.yml`).

## Commands

```
cargo test
cargo build --release
cargo bench -p sentei-core
```

## License

[MIT](LICENSE): free to use, copy, modify and share, keeping the copyright notice.
