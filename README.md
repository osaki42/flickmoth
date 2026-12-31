# Flickmoth

A small, fast film app for the Mac: find a title, pick a stream, watch. Written in [Blood](https://github.com/anomalyco/blood), with [mpv](https://mpv.io) playing the video. Works with Stremio plugins. Free and open source.

![Searching for films in Flickmoth](docs/search.png)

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

## Install
There is no ready-made download yet, so you build it yourself.

You need a Mac with Apple silicon, macOS 15 or later, [Homebrew](https://brew.sh) and Apple's command line tools (`xcode-select --install`).

```sh
curl -fsSL https://blood-lang.org/install.sh | sh -s -- --version 0.0.20
brew install mpv
git clone https://github.com/osaki42/flickmoth.git
cd flickmoth
./build.sh install    # tests, builds, and puts Flickmoth in Applications
```

`./build.sh` alone builds `build/Flickmoth.app` without installing it.

An app built with Homebrew's mpv needs Homebrew's mpv to stay installed, so it won't run on another Mac.

## Plugins
Flickmoth works with Stremio's plugins (add-ons) for movies and shows, unchanged: lists, film details, streams and subtitles. You can browse Stremio's official and community plugins inside the app.

![Browsing plugins](docs/plugins.png)

**Add one from the app**
1. Open **Plugins** and choose **Browse**.
2. Search, or pick Lists, Streams or Subtitles.
3. Press **Add**. If it says **Set up**, the plugin's website opens: choose your options there, copy the install link it gives you, and add it as below.

**Add one with a link**
1. On the plugin's website, copy its install link. It starts with `stremio://` or `https://` and usually ends in `/manifest.json`.
2. In Flickmoth, open **Plugins > Yours**, paste it and press **Add**.

Under **Yours** you can see whether each plugin is working, and configure, turn off or remove it.

**Watch something**
1. Search for a title and open it.
2. Pick a stream under **Watch**. If there are none, add a plugin that supplies streams.

![A film's page](docs/film.png)

**Good to know**
- Flickmoth can't play torrents directly, so torrent-only streams are greyed out. If a plugin supports a service such as Real-Debrid, set that up on the plugin's website and it gives web links, which do play.
- Live TV channels and other kinds of plugin are not supported.
- Built in, for lists and film pages only: Cinemeta, Streaming Catalogs and Mubi. None needs a key.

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

## Making a plugin
Build a website that answers `/manifest.json`, `/catalog`, `/meta`, `/stream` and `/subtitles`, as for Stremio. `tools/test_plugin.py` is a small example.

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
[GPL-3.0](LICENSE): free to use, change and share. If you share a changed version, share its code under the same licence. A built app includes or uses mpv and FFmpeg, which have their own licences.

This product uses the TMDB API but is not endorsed or certified by TMDB. Information courtesy of IMDb (https://www.imdb.com). Used with permission. IMDb's ratings file is for personal, non-commercial use.

Flickmoth is not connected to Stremio, Real-Debrid, or any streaming service named here.
