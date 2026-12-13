# LP Deck

A macOS menu-bar app that turns your desktop into a turntable for Apple Music.
Pick a record from the shelf, watch it land on the platter, and the needle follows the song.

![LP Deck](docs/screenshot.png)

## Features

- A full-desktop scene that sits below your windows, on every Space
- A record shelf for each playlist: click a sleeve to play it
- A tonearm that follows the song: drag it to seek, lift it to stop
- Shuffle, repeat, and a Silver or Black turntable
- A lyrics panel that finds lyrics by itself, a search window for picking the right ones, and an editor for your own words and timing
- Your own pictures on any record's label and vinyl
- Hide the shelf with the playlist key on the deck (or press P)
- Hide the whole turntable to see your desktop, from the menu bar or with ⌃⌥L; the music keeps playing

## Requirements

- macOS 14 or later
- The Music app
- To build: Xcode or the Command Line Tools

## Build and run

```sh
./scripts/build_app.sh
open build/LPDeck.app
```

The app is signed only for your own Mac. The first time, allow LP Deck to control Music
when asked, or later in System Settings > Privacy & Security > Automation.

If you download a built copy instead, macOS may block it because it is not notarized:
right-click the app and choose Open.

## Shortcuts

Click the scene first.

| Key | Action |
|---|---|
| Space | Play or pause |
| ← → | Previous or next song |
| L | Show or hide lyrics |
| P | Show or hide the playlist shelf |
| ⌃⌥L (anywhere) | Hide the turntable to see your desktop, and bring it back |

## Privacy

LP Deck talks to the Music app on your Mac. To find lyrics for songs that have none,
it sends the song title and artist to [LRCLIB](https://lrclib.net). Nothing else leaves your Mac.

## License

MIT
