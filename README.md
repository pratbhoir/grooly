<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/grooly-dark.png">
    <img src="docs/pictures/grooly-light.png" width="330" alt="Grooly">
  </picture>
</h1>

<h3 align="center">Your music. Your groove.</h3>

<p align="center">
  The songs you own, on your own server, with mixes that learn what you like.<br>
  Play them in the browser, on Android, and on Google Cast speakers and TVs.
</p>

<p align="center">
  <a href="CHANGELOG.md"><img src="https://img.shields.io/github/v/tag/pratbhoir/grooly?label=release&color=a4432c" alt="Newest release"></a>
  <a href="https://github.com/pratbhoir/grooly/actions/workflows/docker.yml"><img src="https://img.shields.io/github/actions/workflow/status/pratbhoir/grooly/docker.yml?branch=main&label=tests" alt="Tests"></a>
  <a href="docs/docker.md"><img src="https://img.shields.io/badge/docker-amd64%20%7C%20arm64-1d63ed" alt="Docker image for amd64 and arm64"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-AGPL--3.0-5b2150" alt="Licence: AGPL-3.0"></a>
</p>

<p align="center">
  <a href="#quick-start"><b>Quick start</b></a> ·
  <a href="#what-it-does">What it does</a> ·
  <a href="#android-app">Android app</a> ·
  <a href="#questions">Questions</a> ·
  <a href="docs/docker.md">Docker guide</a>
</p>

<img src="docs/pictures/hero.webp" width="100%" alt="Grooly in a browser and on an Android phone. The browser plays Harbour Lights, with mixes made for the listener below it.">

**Watch the one-minute demo** (voice: [elevenlabs.io](https://elevenlabs.io))

https://github.com/user-attachments/assets/1107b147-97a4-4e7e-b59a-63b967956eac

## Quick start

You need [Docker](https://docs.docker.com/get-docker/) and a folder with music.

```bash
docker run -d --name grooly --restart unless-stopped \
  -p 1971:1971 -v grooly:/data \
  -v /home/me/Music:/music \
  ghcr.io/pratbhoir/grooly:latest
```

Open **http://localhost:1971** and make the owner account. It asks for a setup code, which `docker logs grooly` shows.
Grooly finds your music by itself.

> [!TIP]
> Grooly runs as user 1000. If that user may not write to your music folder, add `--user "$(id -u):$(id -g)"` to the
> command, so that songs can be downloaded there.

<details>
<summary><b>Docker Compose, CasaOS, or without Docker</b></summary>
<br>

**Docker Compose:** put [`compose.yaml`](compose.yaml) in a folder and run this there, with your own music folder:

```bash
echo "MUSIC=/home/me/Music" > .env
docker compose up -d
docker compose logs
```

**CasaOS, Portainer and others:** the [Docker guide](docs/docker.md) says what to set. It also has updates, a folder only
for downloads, and how Grooly [finds speakers and TVs](docs/docker.md#speakers-and-tvs).

**Without Docker** you need [Go](https://go.dev) 1.27 and [Node](https://nodejs.org) 24:

```bash
git clone https://github.com/pratbhoir/grooly.git
cd grooly/server/web && npm ci && npm run build && cd ..
go build -trimpath -ldflags "-s -w" -o bin/grooly .
```

On Windows, end the name with `.exe` and start it with `start-grooly.cmd`. The [server's page](server/README.md) has every
option, and says what needs ffmpeg and yt-dlp.

</details>

## What it does

### Mixes that learn from your listening

Play what you like. After about 30 plays Grooly makes your first mix, and renews it every day from what you play now. It
adds songs you own but have not heard. All of it is worked out on your server.

<img src="docs/pictures/mixes.webp" width="100%" alt="Made for you: two mixes, Your Top 50, On repeat, and lists by decade.">

### Bring your playlists with you

Paste a link from Spotify, YouTube Music or YouTube. Grooly shows which songs you already have, and gets the rest once the
owner says yes. Track a playlist, and songs added to it later come too.

<img src="docs/pictures/bring.webp" width="100%" alt="Three phone screens: paste a link, approve the songs, and see them arrive.">

| Link | What Grooly lists |
|---|---|
| Spotify album | Every song |
| Spotify playlist | The first 100 songs |
| Spotify artist | The 10 most played songs |
| YouTube Music artist | Up to 50 top songs, and the albums |
| YouTube Music album | Every song |
| YouTube playlist | Up to 1,000 songs |

> [!IMPORTANT]
> YouTube's terms do not allow downloading without permission, and copying music can be against the law where you live. Use
> it only for music you may copy. The owner can switch it off.

### Lyrics that follow the song

Line by line, next to the cover, or big across the screen with **Sing**. Hindi, Urdu, Punjabi, Tamil, Korean, Russian and
other scripts can also be shown in English letters.

<img src="docs/pictures/lyrics.webp" width="100%" alt="The player with the lyrics next to the cover. The line being sung is highlighted.">

### Play it on the speakers you have

Send music to Google Cast speakers, speaker groups and TVs, from the browser or the phone. From the browser, it keeps
playing after you close the page.

<img src="docs/pictures/cast.webp" width="100%" alt="Choosing a speaker on the phone, and the player while the kitchen speaker plays.">

## Everything in Grooly

- **Library**: songs, albums, artists, folders, favourites, playlists and fast search, over the music folders you already have
- **Made for you**: daily mixes, Top 50, On repeat, New and unheard, and lists by genre, language and decade
- **Playing**: gapless or fading, even volume, skip silence, sleep timer, and a queue you can reorder
- **Lyrics**: in time with the song, a big Sing view, and other scripts also in English letters
- **Requests**: songs, albums, artists and playlists from a link; approve all or some; track a playlist for new songs
- **Files done right**: downloads arrive as MP3, Opus or M4A with cover, album, year, genre and lyrics inside, when they can be found
- **Tidy up**: correct names and covers, look up missing details, join split albums, and undo it
- **Several people**: each with their own history, mixes and playlists; hide folders from children or guests
- **Your listening**: time, top artists, albums and songs, and a history by day
- **Slow connections**: smaller copies at 256, 128 or 64 kbps, made when they are needed

### What Grooly does not do yet

- **Subsonic apps**: Symfonium, DSub and similar apps cannot connect. Use the web player or the Android app.
- **iPhone app**: in progress. The web player works in the phone's browser.
- **Last.fm and ListenBrainz**: your listening history stays in Grooly.
- **Single sign-on**: accounts are made in Grooly itself.
- **AirPlay, Sonos and DLNA**: only Google Cast speakers and TVs for now.
- **Equaliser**
- **Podcasts and audiobooks**: Grooly is for music only.

## Android app

<img src="docs/pictures/phones.webp" width="100%" alt="The Android app: home, an album, now playing, and music kept on the phone automatically.">

Scan a code in the web player and you are signed in. Download albums or whole playlists for the road, play the music
already on your phone, and share a link to Grooly straight from the Spotify or YouTube app.

| Where | State |
|---|---|
| Web player | Ready |
| Android | Early version, [download the APK](https://github.com/pratbhoir/grooly/releases/latest) for Android 7 or later |
| iPhone and iPad | In progress |
| Google Cast | Ready, from web and Android |
| Android Auto | New, [set it up once](app/README.md#android-auto). Comes with the first release after 0.2.0 |

## Private by design

Grooly sends no usage data anywhere. There are no ads and no accounts outside your server. Lyrics, covers and artist
pictures can come from outside services, and the owner decides which ones may be used. A pasted link is read from the site
it points to.

## Questions

<details>
<summary><b>Do I need a Spotify account?</b></summary>
<br>

No. Grooly reads the song names from the public page of the link. The sound never comes from Spotify. Spotify shows only
the first 100 songs of a playlist, so a longer one comes in part.

</details>

<details>
<summary><b>Where do downloaded songs come from?</b></summary>
<br>

From YouTube Music, with [yt-dlp](https://github.com/yt-dlp/yt-dlp). Grooly takes a recording only when title, artist,
version and length fit. Otherwise it asks you to choose. Songs you already have are not downloaded again.

</details>

<details>
<summary><b>Will Grooly change my music files?</b></summary>
<br>

Not by itself. Files change only when you tick the box to save corrected details in a file. Songs you download or add are
new files, and never replace one. To forbid all writing, set `MUSIC_READ_ONLY=true` with Docker Compose, or end the music
folder with `:ro` in the command above.

</details>

<details>
<summary><b>How soon do my mixes start?</b></summary>
<br>

Right after about 30 plays from 5 artists. They change every day, and more mixes join as you listen.

</details>

<details>
<summary><b>Can I use it on an iPhone today?</b></summary>
<br>

Open the web player in the phone's browser. The iPhone app is being worked on.

</details>

<details>
<summary><b>Can I listen away from home?</b></summary>
<br>

Yes. Put Grooly behind HTTPS or use a VPN. In the Android app you can also download music and play it without a connection.

</details>

<details>
<summary><b>Was Grooly made with AI?</b></summary>
<br>

Yes. Most of the code was written with Claude, an AI coding assistant. I decide what gets built and how it should work, and
I run it on my own server at home. Automated tests run on every release. If you find something wrong, please
[open an issue](https://github.com/pratbhoir/grooly/issues/new/choose).

</details>

## Take part

Found a problem or have an idea? [Open an issue](https://github.com/pratbhoir/grooly/issues/new/choose). Want to help with
the code? Start with [CONTRIBUTING](CONTRIBUTING.md). [What changed](CHANGELOG.md) lists every release.

| Folder | What | Licence |
|---|---|---|
| [`server`](server) | Server (Go) and web player (Svelte) | [AGPL-3.0](LICENSE) |
| [`app`](app) | Android app (Flutter) | [GPL-3.0](app/LICENSE) |
| [`docs`](docs) | [Docker guide](docs/docker.md) and pictures | |

<sub>The pictures show invented artists, songs and covers. Spotify, YouTube and Google Cast belong to their owners. Grooly
is not connected with them.</sub>
