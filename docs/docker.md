# Grooly with Docker

One image holds everything: the server, the web player and ffmpeg. It runs on Intel, AMD and 64-bit ARM computers,
such as a PC, most NAS boxes or a Raspberry Pi 4 or 5.

## Start

1. Make a folder, and put [`compose.yaml`](../compose.yaml) in it.
2. Next to it, make a file called `.env` that says where your music is:

       MUSIC=/home/me/Music

   On Windows: `MUSIC=D:/Music`
3. Start it:

       docker compose up -d

4. Open http://localhost:1971, or the computer's address from another device, such as http://192.168.1.20:1971.
5. Create the owner account. It asks for a **setup code**, so that nobody else can claim your server. To see it:

       docker compose logs

Grooly finds the music by itself and reads it right away.

Without compose:

    docker run -d --name grooly --restart unless-stopped -p 1971:1971 \
      -v grooly:/data -v /home/me/Music:/music:ro ghcr.io/pratbhoir/grooly:latest

## Settings

All of these go in `.env`, and all but `MUSIC` can be left out. Run `docker compose up -d` again after a change.

| Setting | At first | Meaning |
|---|---|---|
| `MUSIC` | | The folder with your music |
| `PORT` | `1971` | The port to open in the browser |
| `TZ` | `Etc/UTC` | Your time zone, such as `Asia/Kolkata`, for the times in the log |
| `PUID`, `PGID` | `1000` | The user Grooly runs as. It must be allowed to read your music. `id -u` and `id -g` show yours |
| `DATA` | a Docker volume | Where accounts, playlists and history are kept. A folder, such as `./data`, must belong to that user |
| `MUSIC_READ_ONLY` | `true` | `false` lets the owner add music files on the Requests page |
| `GROOLY_URL` | | The address phones use, such as `http://192.168.1.20:1971`. Needed only if you open Grooly as `localhost` |
| `IMAGE` | `…/grooly:latest` | Another version, see below |

Keep `DATA` on a drive inside the computer. The database can break on a network share. Music on a share is fine.

## Everyday tasks

| To | Run |
|---|---|
| Update | `docker compose pull` and then `docker compose up -d` |
| See what it says | `docker compose logs -f` |
| Give someone a new password | `docker compose exec grooly grooly -reset-password NAME` |
| Stop | `docker compose down` (your data stays) |

`docker compose down -v` also deletes the data. Download a backup first: Server, Safety, Backup.

## Speakers and TVs

Casting works in Docker, but the search for speakers usually does not cross Docker's own network. Either:

- add each speaker by its address: the cast button, then Add by address (give the speaker a fixed address in your router), or
- on Linux, run Grooly on the computer's network: replace the `ports:` part of `compose.yaml` with `network_mode: host`.

The speaker fetches the songs from Grooly, so open Grooly by the computer's network address, or set `GROOLY_URL`.

## Versions

| Tag | What |
|---|---|
| `latest` | The newest release. Use this one |
| `0.1.0`, `0.1` | One release, or the newest of its line |
| `edge` | The newest work, after every change. It may have rough edges |
| `dev` | Work still being tried out. Use it on a copy of your data: an older Grooly may not open it afterwards |

## Moving from Grooly without Docker

Your accounts, playlists, favourites and history come along, even though the music is at another path.

1. Stop the old Grooly.
2. Copy its `data` folder next to `compose.yaml`, and add `DATA=./data` to `.env`. On Linux the folder must belong to
   the user Grooly runs as: `sudo chown -R 1000:1000 data`
3. Start Grooly and open Server, Folders. Remove the old folder, and add `/music`.

Grooly recognises each song by its sound, so everything finds its place.

## If something is wrong

- **"cannot write to its data folder"**: `DATA` belongs to someone else. Use `chown` as above, or set `PUID` and `PGID`.
- **No songs**: the user may not be allowed to read them. `docker compose exec grooly ls /music` shows what Grooly sees.
- **The phone cannot connect**: open Grooly by the computer's network address, not `localhost`, and show the code again.
- **Docker says the music folder does not exist**: check `MUSIC` in `.env`. Docker Desktop must also be allowed to share that drive.

## Safety

Grooly runs as an ordinary user, without special rights. It can write only to its data and, if you allow it, to your music.
From outside your home, use a VPN or put it behind HTTPS (a reverse proxy).

## Build it yourself

    docker build -t grooly server
    docker/test.sh grooly

The second line tries the image from the first start to playing a song. It needs `bash`, `curl` and `jq`.
