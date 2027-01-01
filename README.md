# Audiobooks

An app for Android and iPhone to listen to audiobooks from your own
[Audiobookshelf](https://github.com/audiobookshelf/audiobookshelf) server.

- **Resume first.** The app opens on your current book, one tap from playing.
- **Player** with chapters, speed for each book, bookmarks, and lock screen and
  headphone controls. Goes back a little after a pause, further after a longer
  one.
- **Safe in a pocket.** The screen goes dark when covered, stray taps on the
  progress bar do nothing, and after a jump one tap goes back.
- **Sleep timer** for minutes or the end of a chapter. It fades out, and a
  shake gives more time.
- **History** of every place you listened to in a book, on any device. A tap
  continues from there.
- **Louder voices** for quiet recordings, and on Android shorter pauses.
- **Notes** on bookmarks, and **statistics** by day and month.
- **Series and authors** have their own pages, with the next book one tap away.
- **Home screen widget** that resumes your book without opening the app.
- **CarPlay** code is included, but needs Apple's approval: see
  [docs/iphone.md](docs/iphone.md).
- **Library** by book, series or author, with search as you type.
- **Offline.** Download books, also while the app is in the background or
  closed. The next one in a series comes by itself over Wi-Fi, and finished ones
  go after a day. Listening done without a connection is sent to the server later.
- **In step with your other devices.** Position, finished books, bookmarks and
  listening time live on the server.

Needs Audiobookshelf 2.26 or newer and an account with a username and password.

## Run it

Install [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or newer, then:

```
flutter run                    # on a connected phone or emulator
flutter build apk --release    # an Android app to install
```

The release build is signed with a debug key until a signing key is set up.

## Code

| Folder | What is in it |
|---|---|
| `lib/api` | Audiobookshelf client and data types |
| `lib/data` | Library cache, progress sync, downloads, settings |
| `lib/player` | Playback, sleep timer, lock screen controls |
| `lib/phone` | Home screen widget and CarPlay |
| `lib/ui` | Screens and theme |

## Tests

```
flutter analyze
flutter test
```

`test/live_server_test.dart` runs only when pointed at a real test server; the
command is at the top of the file. `tool/phone_test.py` uses the
app on an Android emulator with a real server, as the Phone workflow does for
each pull request. To save pictures of the screens in
`build/screens`, run:

```
SCREENSHOTS=1 FLUTTER_ROOT=<path to flutter> flutter test --update-goldens test/screens_test.dart
```

The font is [Albert Sans](https://github.com/usted/Albert-Sans), under the SIL
Open Font License in `assets/fonts/OFL.txt`.
