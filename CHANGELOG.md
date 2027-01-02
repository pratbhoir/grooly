# What changed

## 0.3.0 (2 January 2027)

**New**

- **Android Auto:** your mixes, playlists, library and downloads on the screen of the car, with covers, shuffle, favourites
  and search, also by voice ("Play … on Grooly"). Without the server, the music on the phone still plays. It is the same
  phone app, [set up once](app/README.md#android-auto).
- **About,** at the end of everybody's settings on the web and the phone: the version, the source code, what is new, and a
  place to report a problem or share an idea. The phone also shows the server's version. Grooly opens GitHub only when
  you choose one of these links.

## 0.2.0 (1 January 2027)

**New**

- **Requests with links:** songs, albums, artists and playlists from Spotify, YouTube Music and YouTube, each request with
  a page of its own. The owner approves all or some songs, rejects, pauses, archives or deletes, with Undo.
- **Downloads:** approved songs that are missing are fetched, with cover, album, year, genre and lyrics in the file. MP3 at
  first; Opus and M4A too. They can go to a folder of their own.
- **Tracked playlists:** songs added to a playlist later are asked for or downloaded too. Off until somebody asks for it.
- **Casting from the web player** to Google Cast speakers, speaker groups and TVs.
- **Song details:** see and correct them, find details and covers online, and save them in MP3, FLAC, M4A and Opus files.
- **A home page that grows with you,** on the web and the phone. The first mix appears right after 30 plays from
  5 artists.
- **Lyrics in English letters** for many more scripts.
- **Android:** double tap to favourite, requests, song details, and the new home page.
- **Android, without a network:** the next songs of the queue and the last ones played stay on the phone, so music goes on
  when the connection drops. Automatic downloads can keep the most played songs, favourites and mixes there too.

**Changed**

- `compose.yaml` lets Grooly write to the music folder, so that downloads work at once. It writes only when you download or
  add songs, or save details in a file. `MUSIC_READ_ONLY=true` in `.env` brings back the earlier way.
- On new servers, listing the songs of links and downloading approved songs are on at first.

## 0.1.0 (30 December 2026)

First release: the server, the web player and the Docker image.
