# Grooly server

Your own music, on your own server. One program: the server, the web client and the database.

## Start

Build it first (see below). Then double-click `start-grooly.cmd` on Windows, or run `bin/grooly`. Open http://localhost:1971, create the owner account, then add a music folder.
From another device use the computer's address, such as `http://192.168.1.20:1971`. The first time, that needs the setup code shown in the server's window.

| Option | Setting | Meaning |
|---|---|---|
| `-data` | `GROOLY_DATA` | Where accounts, playlists and history are kept (default `data`) |
| `-addr` | `GROOLY_ADDR` | Address and port (default `:1971`) |
| `-reset-password NAME` | | Gives someone a new password |
| `-health` | | Asks the running server if it is well. Used by Docker |
| | `GROOLY_MUSIC` | A music folder to add at the first start |
| | `GROOLY_URL` | The address phones should use when you open Grooly as `localhost` |
| | `GROOLY_FFMPEG` | Where ffmpeg is, when it is not in the `ffmpeg` folder or on the PATH |

To connect the phone app, open Settings, Devices, Show code, and scan it with Grooly on the phone. Each code works once, for five minutes.

On the server page, "Tidy up" finds missing covers, joins albums that messy tags split, and joins or renames artists and gives them pictures. Joins and names can be undone. Two switches send names to outside services, and both are off until the owner turns them on:

- Covers: album and artist names go to musicbrainz.org, pictures come from coverartarchive.org.
- Artist pictures: artist names go to musicbrainz.org and Wikimedia (Wikidata and Commons), which only has free pictures. The photographer and licence are shown on the artist's page.

What is found is kept in the database, never in the music files.

On the Downloads tab, "List the songs of links" (on at first on new servers; the setup page shows it) reads song names, artists, lengths and cover pictures from the public pages of open.spotify.com and music.youtube.com, never the music. These are not official services, so they can stop working, and the terms of Spotify and YouTube may not allow it. The server fetches the pictures itself, so nobody's browser or phone calls these services.

| Link | What Grooly lists |
|---|---|
| YouTube Music artist | Up to 50 top songs, and the albums, singles and EPs to choose from |
| YouTube Music album | Every song |
| YouTube or YouTube Music playlist | Up to 1,000 songs |
| Spotify album | Every song |
| Spotify playlist | The first 100 songs |
| Spotify artist | The 10 most played songs |

"Download approved songs" (on at first on new servers; the setup page shows it) gets the songs of approved requests that are not in the library yet:

1. It searches YouTube Music for the song, and takes a recording only when title, artist, version and length fit. Otherwise it asks the owner to choose one.
2. [yt-dlp](https://github.com/yt-dlp/yt-dlp) gets the sound, one song at a time. Opus and M4A are kept as YouTube has them; MP3 is converted.
3. Grooly writes title, artist, album, year, track number and cover into the file, and puts it in the folder the owner chose. It never replaces a file.

It needs yt-dlp, ffmpeg and a JavaScript engine (QuickJS, Deno or Node); the Docker image has them. The music folder must be writable. YouTube changes often, so the page has a button that gets the newest yt-dlp from its makers and checks it before use. **YouTube's terms do not allow downloading without permission, and copying music can be against the law where you live. Use it only for music you may copy.**

The Downloads tab of This server says where new songs go: a folder inside the music folder or a separate one (files are called `Main artist - Title`) or among the owner's own songs (Artist/Album folders). Names and folders can be changed for new songs, and songs downloaded earlier can be moved. Everyone who may play a folder sees its songs; the People page can hide it from somebody.

Every request has a page of its own that shows who asked, what has come, what is being downloaded and what needs the owner. The owner can approve only some songs, reject with a reason, pause, stop, reopen and archive. Finished requests go to the archive after 7 days, unless that is switched off.

A requested Spotify or YouTube playlist can be kept up with. Grooly looks at it again every hour, every 6 hours or once a day, and gets only the songs that were added: by itself, with a limit for each week, or after the owner says yes. Songs taken off the playlist stay in Grooly. Only public playlists work, and Spotify shows only the first 100 songs.

Suggested song details wait under Tidy up, Songs. What you do not want to go through can be put aside: one match, several with Select, or many at once with Clean up, which picks out the unlikely ones, those without a match, or a folder. They stay under Skipped and can be brought back. "Never suggest" also keeps a song out of later searches, and a folder can be left out for new songs too. Problems you do not mind can be ignored. The notice on the home page can be hidden until there are new matches.

## Speakers and TVs

The cast button in the player lists the Google Cast speakers and TVs on the server's network. The server talks to
the speaker and keeps the queue, so the page is only a remote control: it works in any browser, also over plain
`http`, and the music goes on when the page is closed.

- The speaker must be able to reach Grooly. Open it by its network address (`http://192.168.1.20:1971`) or set `GROOLY_URL` to one the speaker can use.
- A speaker that is not found by itself can be added by its IP address (owner only). This is the usual case in Docker.
- A speaker fetches songs from addresses nobody can guess, without signing in. They stop working when casting stops.
- With HTTPS, the certificate must be one the speaker trusts. A self-made one does not work.
- Guests cannot use the speakers. Members and children can only from the home network, unless the owner allows more
  (This server, Server). Behind a proxy, it must say whom it speaks for, with `X-Forwarded-For` or the like. See
  [who may use the speakers](../docs/docker.md#who-may-use-the-speakers).

## ffmpeg

Two things need [ffmpeg](https://ffmpeg.org), and only these: Grooly works without it. Put the program in an `ffmpeg` folder next to Grooly's own folder `bin`, or have it on the PATH.

- **Measuring** (off at first): finds how loud each song is and where it is silent at the start and end. About a second a song, once. Even volume and Skip silence use it.
- **Smaller files**: 256, 128 or 64 kbps for phones and slow connections (Opus, or AAC where a browser needs it). A file is never made bigger than it was. Copies are kept in `data/copies`, 10 GB at most unless changed, and the ones not played for longest go first. They can be deleted at any time.

Settings, Playback decides how songs follow each other (as they are, without a gap, or fading), whether loud and quiet recordings play at the same level, and how shuffle works. These are kept in each browser. Even volume uses what Grooly measured, or else ReplayGain, R128 or iTunes notes in the music files; songs without either play as they are. Press `/` to search from any page.

Grooly writes to the music folders only when it is asked to: it saves files the owner adds and songs it downloads, moves downloaded songs, and saves corrected details in a file when the owner ticks the box. A downloaded or added song never replaces a file.
Outside your home, put it behind HTTPS (a reverse proxy) or use a VPN.

## Docker

`docker build -t grooly .` makes an image with everything in it. See [Grooly with Docker](../docs/docker.md).

## Build

Needs Go 1.27 and Node 24.

    cd web && npm ci && npm run build && cd ..
    go build -trimpath -ldflags "-s -w" -o bin/grooly .

On Windows, end the name with `.exe`: `bin/grooly.exe`.

Tests: `go test ./...` and, in `web`, `npm run check` and `npm test`. The tests that need ffmpeg are skipped unless `GROOLY_FFMPEG` says where it is.
To change the web client, run the server and `npm run dev` in `web`.
For a library of invented songs to try things on: `go run ./tone/demo FOLDER`.

## Where things are

`links` reads links and lists. `store` holds the database, scanner, search, mixes and requests. `api` answers the web client and apps. `web` is the client (Svelte). `tone` makes test files.

## Licence

AGPL-3.0. See `LICENSE`.
