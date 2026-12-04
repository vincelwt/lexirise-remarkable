# Lexirise for reMarkable

The official open-source [Lexirise](https://lexirise.app) client for reMarkable tablets, built for [AppLoad](https://github.com/asivery/rm-appload) on top of Vellum and XOVI.

Read comics with tap-to-lookup speech bubbles, review your FSRS flashcards, and practice handwriting characters and vocabulary with the reMarkable Marker. Everything syncs directly with your Lexirise account and queues automatically when you are offline.

## Features

- **6-Digit One-Tap Pairing**: Generate a one-time 6-digit code in [Lexirise Settings](https://lexirise.app/settings) (Account -> reMarkable) and tap it on the tablet keypad. No manual URLs or API keys to type.
- **Interactive Comic Reader**: Browse your Lexirise library and catalog in a visual cover grid. Chapters open immediately on the first page and stream/prefetch upcoming pages in parallel, with an optional background **Save** button for full offline caching. Turn the tablet sideways (or tap **Rotate** + **Fit Width**) to read vertical manga larger in landscape. Tall webtoon strips slice cleanly between speech bubbles so bubbles are never cut in half. Tap any speech bubble to inspect words, toggle translations, mark word status (New / Learning / Familiar / Known), or ask for a contextual explanation.
- **Native-Speed E-Ink Writing & Marker Plus Scrubber**: Every handwriting canvas uses AppLoad's `DisplayMethodArea.UFast` ultra-fast e-ink pen waveform with incremental stroke rendering, stylus palm rejection, pressure-sensitive lines, and automatic Marker Plus tail-eraser (scrubber) detection via Linux evdev.
- **Spaced Repetition Review (FSRS)**: Study Today, All Due, Decks, Recent Words, or Cram sessions with an optional stylus scratchpad and Again / Hard / Good / Easy ratings synced straight into your Lexirise FSRS schedule and streaks.
- **Character Practice (Tianzi-ge)**: Practice Hanzi, Kanji, Kana, and Hangul pulled directly from your due and learning Lexirise vocabulary. Each sheet shows stroke count, reading, gloss, component breakdown, a toggleable ghost trace guide, six Tianzi-ge handwriting squares, and one-tap controls to update or drill the linked Lexirise words.
- **Word Practice (Active Handwriting Recall)**: Practice writing words from memory using English meanings, cloze context sentences, and optional reading hints on ruled e-ink paper. Grade your recall directly into reverse FSRS reviews or run free writing drills on recent words.
- **Offline First**: Downloaded comic chapters, vocabulary edits, reading progress, and FSRS reviews cache locally on the tablet and sync back to Lexirise whenever Wi-Fi reconnects.

## Supported Devices

| Device | Architecture | Release Bundle |
| --- | --- | --- |
| reMarkable Paper Pro | `aarch64` | `lexirise-remarkable-rmpp.tar.gz` |
| reMarkable Paper Pro Move | `aarch64` | `lexirise-remarkable-rmpp.tar.gz` |
| reMarkable 2 | `armv7` | `lexirise-remarkable-rm2.tar.gz` |

Requires a **Lexirise Pro** subscription and **Developer Mode** enabled on your reMarkable tablet.

---

## Installation

### Step 1: Enable Developer Mode and SSH

1. On your reMarkable tablet, enable Developer Mode under **Settings -> General -> Software -> Developer mode** (back up local files first, as enabling Developer Mode factory-resets the tablet).
2. Find your tablet's IP address and root SSH password under **Settings -> General -> Help -> Copyrights and licenses** (or **About -> General information**).
3. Connect over SSH from your computer:
   ```bash
   ssh root@<tablet-ip>
   ```

### Step 2: Install Vellum and AppLoad (one-time setup)

If you do not already have [Vellum](https://vellum.delivery) and [AppLoad](https://github.com/asivery/rm-appload) installed on your tablet, run the following commands over SSH on the tablet:

```bash
# Install Vellum package manager (installs under /home/root)
sh -c "$(wget -qO- https://vellum.delivery/install.sh)"

# Install XOVI and AppLoad
vellum add appload

# Build the Qt resource hashtable for your firmware version (takes ~65 seconds)
/home/root/xovi/rebuild_hashtable

# Start XOVI / xochitl
/home/root/xovi/start
```

> Note: After a reMarkable firmware update, re-run `vellum reenable` and `/home/root/xovi/rebuild_hashtable` if AppLoad does not appear in the left sidebar.

### Step 3: Install Lexirise

#### Option A: Install prebuilt release directly on the tablet (Recommended)

SSH into your reMarkable and run the commands for your model.

**For reMarkable Paper Pro / Paper Pro Move:**
```bash
mkdir -p /home/root/xovi/exthome/appload/lexirise /home/root/.local/share/lexirise-remarkable
wget -qO /tmp/lexirise.tar.gz \
  https://github.com/vincelwt/lexirise-remarkable/releases/latest/download/lexirise-remarkable-rmpp.tar.gz
tar -xzf /tmp/lexirise.tar.gz -C /home/root/xovi/exthome/appload/lexirise
rm -f /tmp/lexirise.tar.gz
chown -R root:root /home/root/xovi/exthome/appload/lexirise
chmod 644 /home/root/xovi/exthome/appload/lexirise/manifest.json \
          /home/root/xovi/exthome/appload/lexirise/icon.png \
          /home/root/xovi/exthome/appload/lexirise/resources.rcc
chmod 755 /home/root/xovi/exthome/appload/lexirise/backend/entry
/home/root/xovi/start
```

**For reMarkable 2:**
Replace `lexirise-remarkable-rmpp.tar.gz` above with `lexirise-remarkable-rm2.tar.gz`.

#### Option B: Build and deploy from source

Requirements on macOS or Linux:
- [Rust](https://rustup.rs) with the musl cross target for your tablet (`rustup target add aarch64-unknown-linux-musl` for Paper Pro / Move, or `rustup target add armv7-unknown-linux-musleabihf` for rM2)
- [Bun](https://bun.sh) (used to compile `resources.rcc` without needing a full Qt SDK install) or Qt's `rcc`

No C cross-compiler or OpenSSL SDK is required: the Rust backend uses pure-Rust TLS (`rustls` + `rustls-rustcrypto`) and links statically with Rust's bundled `rust-lld`.

```bash
git clone https://github.com/vincelwt/lexirise-remarkable.git
cd lexirise-remarkable

# Build and deploy over SSH (default target: rmpp; pass --target rm2 for reMarkable 2)
./install.sh <tablet-ip>
```

---

## Pairing with Lexirise

1. On your phone or computer, sign in to [lexirise.app/settings](https://lexirise.app/settings), open **Account -> reMarkable**, and click **Connect reMarkable**.
2. A one-time 6-digit pairing code appears (valid for 10 minutes).
3. On your reMarkable tablet, open the left sidebar -> **AppLoad** -> **Lexirise**.
4. Tap the 6 digits on the keypad. The tablet pairs automatically and your Settings page confirms the connected device.

You can disconnect a tablet at any time from either the tablet's **Settings** screen or **Account -> reMarkable** on the web.

---

## Architecture

- `ui/`: Pure QtQuick QML views compiled into `resources.rcc` (`PairView`, `LibraryView`, `ComicReaderView`, `LookupSheet`, `ReviewView`, `CharacterPracticeView`, `WordPracticeView`, `WritingCanvas`, `SettingsView`).
- `backend/`: Static Rust binary communicating with QML over AppLoad's `AF_UNIX SOCK_SEQPACKET` IPC socket, talking to `https://api.lexirise.app`, streaming comic pages on demand with parallel prefetch and thumbnail caching, watching the marker evdev device passively for Marker Plus eraser switches, and persisting local chapters and offline sync queues under `/home/root/.local/share/lexirise-remarkable`.
- `scripts/build-rcc.ts`: Zero-dependency Qt Binary Resource Compiler (RCC v3) so `resources.rcc` builds cleanly on macOS and Linux without a Qt toolchain.

For local development against a staging or local Lexirise server, set `LEXIRISE_API_URL` in the backend process environment.

## Testing

```bash
bun test scripts/build-rcc.test.ts
cargo test --manifest-path backend/Cargo.toml
```

## License

MIT
