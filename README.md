# Flickmoth

A small, fast film app for the Mac: find a title, pick a stream, watch. Written in [Blood](https://github.com/anomalyco/blood), with [mpv](https://mpv.io) playing the video.

**Flickmoth hosts no films and comes with no plugin that supplies streams.** It plays your own files, and what the plugins you add give it. Use it only for things you have the right to watch.

Early version (0.1.0), for Macs with Apple silicon and macOS 13 or later.

**Linux and Windows:** not yet tested, and not ready to use. Blood supports Linux, and Windows experimentally, but Flickmoth's player, downloader and build script are still Mac-only. Help is welcome.

## What it does
- **Home:** movies and shows, search, and filters for genre, IMDb rating, age, year and country.
- **Streams:** every stream your plugins offer, filtered by 4K, 1080p or 720p.
- **Continue watching:** carries on where you stopped, ticks finished episodes and plays the next one.
- **Subtitles and sound:** pick languages, timing, size and height while watching.
- **My list, History and Stats:** kept on your Mac only.
- **Open file:** drop a film on the window, or press Cmd+O.
- **Four themes:** Moth, Midnight, Velvet and Forest.

## Build
You need Apple's command line tools, Blood 0.0.20 and mpv.

```sh
xcode-select --install
brew install mpv
./build.sh            # tests, then builds build/Flickmoth.app
./build.sh install    # also replaces /Applications/Flickmoth.app
```

An app built with Homebrew's mpv needs Homebrew's mpv to stay installed, so it won't run on another Mac.

## Player keys
| Key | Does |
|---|---|
| Space | Pause |
| Left / Right | Skip 10 seconds |
| Up / Down, M | Volume (to 200%), mute |
| S, C | Subtitles panel, subtitles on or off |
| A | Sound panel |
| G / H | Subtitle timing |
| - / = | Subtitle size |
| Shift+N | Next episode |
| F, Esc | Full screen, go back |

## Plugins
Flickmoth uses plugins made for Stremio, unchanged. Browse them in the app or paste an install link; `flickmoth://` links open the app, which asks before adding.

- Only web links play. Torrent-only streams are greyed out.
- Built in, for lists and film pages only: Cinemeta, Streaming Catalogs and Mubi. None needs a key.
- To make one, build a website that answers `/manifest.json`, `/catalog`, `/meta`, `/stream` and `/subtitles`. `tools/test_plugin.py` is a small example.

## Your data
Everything is in small files in `~/Library/Application Support/Flickmoth`. There is no account and no tracking by Flickmoth. Searches and titles you open go to Cinemeta, TMDB (with a key) and your plugins.

- Plugin links can hold private keys. The file is readable only by you, and plugin traffic is never cached to disk. **Never paste these links into a bug report.**
- Stream links are never saved.
- A free TMDB key is optional. It adds age ratings, and takes over when Cinemeta is down.

## The code
| File | Its job |
|---|---|
| `main.blood` | Runs the window, saves files, drives tests |
| `screens.blood` | Draws pages and handles clicks |
| `plugins.blood` | Reads plugins |
| `tmdb.blood` | Reads TMDB |
| `stats.blood` | Watch diary and Stats page |
| `net.m` | Downloads in the background |
| `player.m` | Lets mpv draw straight onto the graphics chip |

Drive the app without touching your own data:

```sh
build/Flickmoth.app/Contents/MacOS/flickmoth --data /tmp/flickmoth-test \
  --steps "wait,search:dune,wait,show:0,wait,report,shot:/tmp/dune.png,quit"
```

`--main URL` stands in for Cinemeta; a dead address tests the TMDB backup. The full list of steps is in `main.blood`.

Bug reports and small pull requests are welcome. Run `./build.sh` first; see [ROADMAP.md](ROADMAP.md) for ideas.

## Licence and credits
[GPL-3.0](LICENSE). A built app includes or uses mpv and FFmpeg, which have their own licences.

This product uses the TMDB API but is not endorsed or certified by TMDB. Information courtesy of IMDb (https://www.imdb.com). Used with permission. IMDb's ratings file is for personal, non-commercial use.

Flickmoth is not connected to Stremio, Real-Debrid, or any streaming service named here.
