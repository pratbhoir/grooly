# Grooly

<img src="branding/grooly-icon-512.png" width="96" alt="Grooly icon">

*Your music. Your groove.*

An Android player for your own music, streamed from your own Grooly server (`../server`).

This is an **early version**. [Download the APK](https://github.com/pratbhoir/grooly/releases/latest) from the newest release and open it on
your phone (Android 7 or later). Allow your browser or file app to install it when Android asks. To update, install the newer
file over it.

You can also [build it yourself](#build). Android treats an app with another signing key as a different one, so uninstall
yours before changing between the two. That removes its downloads and settings from the phone.

## What works

- Sign in by scanning the web client's code (Settings, Devices), or by typing the address
- Home, Search, Library, albums, artists, folders and favourites
- Now Playing, synced lyrics (other scripts such as Hindi, Urdu, Punjabi or Tamil also in English letters), queue editing, shuffle, repeat and a sleep timer
- Playlists: make, fill, sort, rename, pin and delete them, shared with the web client
- Downloads of songs, albums, artists, playlists and whole folders, with covers and lyrics, playable without the server
- Music files already on the phone, with their covers, next to the server's
- A history of what was played, by day
- Playing on Google Cast speakers, groups and TVs
- [Android Auto](#android-auto): your mixes, playlists, library and downloads on the screen of the car, also by voice
- Scanning the server for new music, for admin accounts
- Lock screen and headset controls; plays made offline are counted later
- Lists made for you, such as Top 50 and mixes, which can be downloaded too
- Your listening: time, top artists, albums and songs
- Asking for music with a YouTube, YouTube Music or Spotify link, also straight from those apps' Share button.
  Each request has a page with every song and how far it is. The owner approves all or some of them there.
  A playlist can be tracked, so that songs added to it later are asked for or downloaded too

`lib/core/api.dart` holds every request to the server, and `lib/core/answers.dart` turns the answers into what the
screens use.

## Android Auto

Nothing is installed in the car. Android Auto shows the app on your phone. It hides apps that do not come from the
Play Store until you allow them, once:

1. On the phone, open Android's Settings and search for **Android Auto**.
2. Scroll down and tap **Version** ten times, then agree to the developer settings.
3. Open the menu at the top right, **Developer settings**, and switch on **Unknown sources**.
4. Connect the phone to the car. If Grooly is not among the apps, look under **Customise launcher** in the same settings.

Without the server, for example on a road with no signal, the lists show the music that is on the phone. Lyrics, requests and
settings stay on the phone.

## Build

You need Flutter 3.50 or later and the Android SDK.

    flutter pub get
    flutter build apk --release

The file is `build/app/outputs/flutter-apk/app-release.apk`. Without a key of your own it is
signed with this computer's debug key, which is fine for testing only.

### Your own signing key

Make it once, before publishing. Android accepts updates only from the same key, so keep the file and its
password somewhere safe and never put them in the project's repository.

1. Run this and choose a password when asked:

       keytool -genkeypair -v -keystore grooly-release.jks -alias grooly -keyalg RSA -keysize 4096 -validity 10000

2. Create `android/key.properties`, which Git ignores:

       storeFile=C:/safe/place/grooly-release.jks
       storePassword=your password
       keyAlias=grooly

## Try it without a real server

    python tool/demo_server.py

In the Android emulator, connect to `10.0.2.2:1980` with user `demo` and password `demo`.
The demo server creates its own quiet test tones. Its album names, lyrics and covers were made up for this project.

## Test

    flutter analyze
    pip install protobuf   # for the pretend speaker, which also needs openssl (it comes with Git)
    flutter test

`test/grooly_test.dart` runs the app against a real Grooly server. It needs a folder of invented songs, and is skipped without one:

    cd ../server && go run ./tone/demo C:/some/folder
    cd ../app && GROOLY_MUSIC=C:/some/folder flutter test test/grooly_test.dart

**Settings, Playback checks** in the app finds one song of each file type in your library and
records long screen-off playback.

## Licence

GPL-3.0. See `LICENSE`.
