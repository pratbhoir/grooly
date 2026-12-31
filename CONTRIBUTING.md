# Helping with Grooly

Thank you for wanting to help. Reports, ideas and code are all welcome.

## Report a problem

[Open an issue](https://github.com/pratbhoir/grooly/issues/new/choose) and say what you did, what you expected and what
happened. Please leave out passwords, setup codes and your server's public address. Security problems go
[another way](SECURITY.md).

## Change the code

For anything bigger than a small fix, open an issue first, so that nobody does the work twice.

| Part | Needs | Tests |
|---|---|---|
| [`server`](server/README.md#build) | Go 1.27 | `go vet ./...` and `go test ./...` |
| `server/web` | Node 24 | `npm run check` and `npm test` |
| [`app`](app/README.md#build) | Flutter 3.50 | `flutter analyze` and `flutter test` |

To try things without your own music, make a library of invented songs:

```bash
cd server
go run ./tone/demo SOME_FOLDER
```

## Before you send it

- One change for each pull request, with a test where it makes sense.
- Look at web pages from 360 pixels wide up to a large screen.
- Write texts in plain, short words.
- Pictures and tests use only invented artists, songs and covers.
- The server's part is under AGPL-3.0 and the app's under GPL-3.0. What you send in comes under the same licence.
