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

Grooly writes to your music only when you download or add songs, or save corrected details in a file. For that, the
user it runs as (1000, unless you set `PUID` and `PGID`) must be allowed to write there. If it is not, the Downloads
tab of This server says so.

Without compose:

    docker run -d --name grooly --restart unless-stopped -p 1971:1971 \
      -v grooly:/data -v /home/me/Music:/music ghcr.io/pratbhoir/grooly:latest

## Settings

All of these go in `.env`, and all but `MUSIC` can be left out. Run `docker compose up -d` again after a change.

| Setting | At first | Meaning |
|---|---|---|
| `MUSIC` | | The folder with your music |
| `PORT` | `1971` | The port to open in the browser, on either kind of network |
| `COMPOSE_FILE` | `compose.yaml` | `compose.yaml:compose.host.yaml` uses the computer's own network, see [Speakers and TVs](#speakers-and-tvs) |
| `TZ` | `Etc/UTC` | Your time zone, such as `Asia/Kolkata`, for the times in the log |
| `PUID`, `PGID` | `1000` | The user Grooly runs as. It must be allowed to read your music. `id -u` and `id -g` show yours |
| `DATA` | a Docker volume | Where accounts, playlists and history are kept. A folder, such as `./data`, must belong to that user |
| `MUSIC_READ_ONLY` | `false` | `true` forbids Grooly to write to your music. Then you cannot add files or download songs there, or save corrected details in your files. Playing works as before |
| `DOWNLOADS` | | A folder only for downloaded songs, see [A downloads folder](#a-downloads-folder) |
| `GROOLY_URL` | | The address phones use, such as `http://192.168.1.20:1971`. Needed only if you open Grooly as `localhost` |
| `IMAGE` | `…/grooly:latest` | Another version, see below |

Keep `DATA` on a drive inside the computer. The database can break on a network share. Music on a share is fine.

## A downloads folder

Downloaded songs, and files you add for a request, can stay apart from your own songs. This server, Downloads
has two ways:

- **A folder inside my music folder**, such as `/music/Downloads`. The simplest: nothing to add.
- **A separate folder**. It needs a volume of its own. Your music can then be read-only (`MUSIC_READ_ONLY=true`), and on the People page you can
  hide the folder from somebody.

For a separate folder:

1. Make a folder beside your music, not inside it. The user of `PUID` and `PGID` must be allowed to write there.
2. Put [`compose.downloads.yaml`](../compose.downloads.yaml) beside `compose.yaml`, and add this to `.env`:

       COMPOSE_FILE=compose.yaml:compose.downloads.yaml
       DOWNLOADS=/home/me/Downloads

3. Run `docker compose up -d`.
4. Open This server, Downloads, and choose **A separate folder**.

Songs that were downloaded into your own music before can be moved there on the same page. Grooly must still be
allowed to write to your music while it moves them.

**CasaOS, Portainer and others that take one file:** add this under `volumes:` of the service, with your own folder:

```yaml
      - type: bind
        source: /home/me/Downloads
        target: /downloads
        read_only: false
```

`MUSIC_READ_ONLY`, `PUID` and `PGID` do nothing there unless the file uses them. What counts is `read_only:` of the
`/music` volume, and `user:`.

## Everyday tasks

| To | Run |
|---|---|
| Update | `docker compose pull` and then `docker compose up -d` |
| See what it says | `docker compose logs -f` |
| Give someone a new password | `docker compose exec grooly grooly -reset-password NAME` |
| Stop | `docker compose down` (your data stays) |

`docker compose down -v` also deletes the data. Download a backup first: Server, Safety, Backup.

## Speakers and TVs

Casting works either way. What differs is whether Grooly can **search** for speakers: the search does not cross
Docker's own network.

**Keep the usual network** and add each speaker by its address: the cast button, then Add by address. Give the speaker
a fixed address in your router, so that it stays the same.

**Or use the computer's network** (Linux only), and speakers are found by themselves:

1. Put [`compose.host.yaml`](../compose.host.yaml) beside `compose.yaml`.
2. Add this to `.env`, with `PORT` only if you want another port than 1971:

       COMPOSE_FILE=compose.yaml:compose.host.yaml
       PORT=8080

3. Run `docker compose up -d`. Grooly is now at `http://` your computer's address `:8080`.

To go back, remove the `COMPOSE_FILE` line and run it again. Your data stays.

On the computer's network:

- Pick a port from 1024 up that nothing else uses. If it is taken, `docker compose logs` says so.
- A firewall on the computer now applies to Grooly. Open the port for your home network. If speakers are still not
  found, the firewall may be dropping their answers; adding them by address works then.
- If Docker says it does not know `!reset`, update Docker Compose.
- Docker Desktop on Windows or Mac is not the computer's network in the same way, so keep the usual network there
  and add speakers by address.

**CasaOS, Portainer and others that take one file:** remove `ports:` and `networks:` from the service, and add:

```yaml
    network_mode: host
    environment:
      GROOLY_ADDR: ":8080" # the port you want
```

### Who may use the speakers

The speakers are in your home, so not everyone who can sign in may use them from the web player:

| | On your home network | From outside |
|---|---|---|
| Owner | yes | yes |
| Member, child | yes | only if you allow it: This server, Server, Speakers and TVs |
| Guest | no | no |

Somebody who leaves the home network while casting is cut off, and the speaker falls silent. This has nothing to do with
the phone app, which plays on the speakers near the phone.

Grooly takes an address such as `192.168.…` or `10.…` to be at home, and follows what a reverse proxy or tunnel says
about its visitor (`X-Forwarded-For`, `X-Real-IP`, `Forwarded`, Cloudflare's header). A proxy or tunnel that says
nothing makes everyone look at home, so have it send one of these. Docker Desktop and rootless Docker can hide the
visitor's address in the same way, and so can a published port reached over IPv6 when Docker's network has no IPv6
(host networking avoids that). A VPN such as Tailscale counts as outside.

Either way the speaker fetches the songs from Grooly, so open Grooly by the computer's network address, or set
`GROOLY_URL`, with the port: `http://192.168.1.20:8080`.

## Versions

| Tag | What |
|---|---|
| `latest` | The newest release. Use this one |
| `0.3.0`, `0.3` | One release, or the newest of its line |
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
