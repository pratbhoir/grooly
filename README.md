<p align="center"><img src="app/branding/grooly-icon-512.png" width="112" alt="Grooly icon: white sound bars on black"></p>
<h1 align="center">Grooly</h1>
<p align="center"><b>Your music. Your groove.</b><br>A self-hosted music server with a web player and an Android app.</p>

![The web player's home page](docs/web-home.jpg)

Grooly plays the music files you already own, from your own computer, on all your devices. The server is a single
program with the web player and the database inside.

> **Early version.** It works and is tested, but you still build the Android app yourself.

## What it does

- **Your library**: songs, albums, artists, folders, favourites, playlists and search
- **Lyrics** that follow the song, with Hindi, Urdu, Punjabi, Tamil, Korean, Russian and other scripts also in English letters so you can sing along
- **Made for you**: Top 50, On repeat and mixes from what you play, plus listening stats and history
- **Even volume, gapless playing and fading** between songs
- **Several people**, each with their own playlists and history, and an owner who runs the server
- **Requests**: people paste a link to a song or playlist, and the owner decides what to add. A playlist can be tracked to get songs added to it later
- **Tidy up**: take website names and other junk out of song names, find missing covers, and join albums or artists that
  messy tags split. The owner can see and correct any song's details, and undo it. Missing artists, albums and
  years can be looked up online, off until you switch it on, and checked while your file plays or skipped, one
  by one or many at once. A cover can be your own picture or one found online. Your files stay as they are, unless
  you tick a box to save one song's details in its MP3, FLAC or M4A file too, so that other apps show them

Both the web player and the Android app play on **Google Cast** speakers and TVs. The app adds **downloads**
for offline listening and the music already on your phone.

| Now playing | Album |
|---|---|
| ![Lyrics next to the cover](docs/web-player.jpg) | ![An album page](docs/web-album.jpg) |

![The Android app: home, now playing, an album and an artist](docs/phone.png)

## Start

With [Docker](https://docs.docker.com/get-docker/), put [`compose.yaml`](compose.yaml) in a folder and run this there, with
your own music folder:

    echo "MUSIC=/home/me/Music" > .env
    docker compose up -d
    docker compose logs

Open http://localhost:1971 and create the owner account with the setup code from the log. A second step, “Set up your
music”, lets you choose the music folder, whether to tidy song names, and whether to look up missing details online.
For another port, add `PORT=8080` to `.env`. The [Docker page](docs/docker.md) has the settings, updates,
moving an existing library, and how to let Grooly [find speakers and TVs](docs/docker.md#speakers-and-tvs).

### Without Docker

You need [Go](https://go.dev) 1.27 and [Node](https://nodejs.org) 24.

    git clone https://github.com/pratbhoir/grooly.git
    cd grooly/server/web
    npm ci
    npm run build
    cd ..
    go build -trimpath -ldflags "-s -w" -o bin/grooly.exe .

On Linux and macOS, leave out `.exe`. Then start `bin/grooly` (on Windows, `start-grooly.cmd`), open
http://localhost:1971, create the owner account and add a music folder.

[ffmpeg](https://ffmpeg.org) is optional. It is needed only for measuring loudness and for smaller files on slow
connections. The [server's page](server/README.md) has all options, and the [app's page](app/README.md) says how to
build the Android app.

Using it outside your home? Put it behind HTTPS or a VPN.

## Privacy

Grooly sends no usage data anywhere. Looking up lyrics, covers and artist pictures uses outside services, and the
owner can switch each of them on or off. A link pasted on the Requests page is read from the site it points to.

## What is where

| Folder | What | Licence |
|---|---|---|
| [`server`](server) | Server (Go) and web player (Svelte) | [AGPL-3.0](LICENSE) |
| [`docs/docker.md`](docs/docker.md) | Running it with Docker | |
| [`app`](app) | Android app (Flutter) | [GPL-3.0](app/LICENSE) |

The pictures show invented artists, songs and covers.
