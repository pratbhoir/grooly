#!/usr/bin/env bash
# Tries a Grooly image the way a new user would: with compose.yaml, from the first start to a song,
# and then on the computer's own network, on another port, with compose.host.yaml and a downloads folder.
#   docker/test.sh IMAGE
set -euo pipefail
cd "$(dirname "$0")/.."
image=${1:?Usage: docker/test.sh IMAGE}
work=$(mktemp -d)
mkdir "$work/music" && chmod 755 "$work" && chmod 777 "$work/music"

export IMAGE=$image MUSIC=$work/music PORT=${PORT:-19710} COMPOSE_PROJECT_NAME=grooly-test
at=http://127.0.0.1:$PORT/api/v1
dc() { docker compose -f compose.yaml "$@"; }

ok() { echo "  ok  $*"; }
# On GitHub the reason is also shown on the page of the run, not only in the log.
tell() { [ -z "${GITHUB_ACTIONS:-}" ] || echo "::error file=docker/test.sh::$(tr '\r\n' '  ' <<<"$*" | cut -c1-900)"; }
fail() { echo "  NOT OK  $*" >&2; tell "$*"; exit 1; }
trap 'tell "a command failed in line $LINENO"' ERR
end() {
  code=$?
  [ $code = 0 ] || { echo "--- log"; dc logs --no-color || true; }
  dc down -v --timeout 10 >/dev/null 2>&1 || true
  rm -rf "$work"
  exit $code
}
trap end EXIT

healthy() {
  for _ in $(seq 90); do
    case $(docker inspect -f '{{.State.Health.Status}}' grooly 2>/dev/null) in healthy) return ;; esac
    sleep 1
  done
  fail "it did not become healthy"
}
call() { curl -fsS --max-time 60 -H 'Content-Type: application/json' ${token:+-H "Authorization: Bearer $token"} "$@"; }

echo "Trying $image"
# The image's own ffmpeg makes the song, so this also proves that ffmpeg works.
docker run --rm -u 0 --entrypoint ffmpeg -v "$work/music:/out" "$image" -v error \
  -f lavfi -i sine=frequency=330:duration=20 -ac 2 -metadata title="Small Tide" -metadata artist="Mira Vale" -metadata album="Paper Boats" /out/song.flac
docker run --rm -u 0 --entrypoint chmod -v "$work/music:/out" "$image" 644 /out/song.flac
ok "ffmpeg made a song"

dc up -d --quiet-pull
healthy
ok "started, and says it is healthy"
[ "$(docker exec grooly id -u)" = 1000 ] || fail "it does not run as an ordinary user"
docker exec grooly sh -c 'touch /usr/x 2>/dev/null' && fail "it can write where it should not"
docker exec grooly sh -c 'touch /music/x && rm /music/x' || fail "it may not write to the music folder, so nothing could be downloaded"
ok "runs as an ordinary user, and can write only to its data and the music"

password=$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')
curl -fsS "http://127.0.0.1:$PORT/" | grep -q '<title>Grooly' || fail "no web player"
[ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' -d "{\"name\":\"Test\",\"password\":\"$password\",\"code\":\"wrong\"}" "$at/setup")" = 403 ] || fail "a wrong setup code was taken"
code=$(dc logs --no-color --no-log-prefix | sed -n 's/.*Setup code.*: \([A-Z0-9-]*\).*/\1/p' | tail -1)
[ -n "$code" ] || fail "no setup code in the log"
token=$(call -d "{\"name\":\"Test\",\"password\":\"$password\",\"code\":\"$code\"}" "$at/setup" | jq -r .token)
[ -n "$token" ] && [ "$token" != null ] || fail "no account"
ok "the setup code from the log makes the owner"

song=
for _ in $(seq 60); do
  song=$(call "$at/songs?limit=5" | jq -r '.[0].id // empty')
  [ -n "$song" ] && break
  sleep 1
done
[ -n "$song" ] || fail "the music in /music was not found"
ok "found the music by itself"

call "$at/songs/$song/audio" -o "$work/whole"
cmp -s "$work/whole" "$work/music/song.flac" || fail "the song arrived changed"
[ "$(call -r 0-99 -o /dev/null -w '%{http_code}' "$at/songs/$song/audio")" = 206 ] || fail "no part of a song"
got=$(call -D - -o "$work/small" "$at/songs/$song/audio?quality=saving&as=opus" | tr -d '\r' | sed -n 's/^grooly-quality: //Ip')
[ "$got" = saving ] && [ "$(wc -c < "$work/small")" -lt "$(wc -c < "$work/whole")" ] || fail "no smaller file ($got)"
ok "plays the song, a part of it, and a smaller copy"

[ "$(call -X POST -o /dev/null -w '%{http_code}' -d '{"address":"http://192.168.1.20:1971"}' "$at/pair")" = 200 ] || fail "no code for phones"
[ "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" -H 'Content-Type: application/json' -d '{"address":"http://localhost:1971"}' "$at/pair")" = 409 ] || fail "phones were sent to the container's own address"
ok "sends phones to an address they can reach"

about=$(docker exec grooly yt-dlp --ignore-config -v --js-runtimes quickjs 2>&1 || true) # without a link it ends with an error
grep -q 'JS runtimes: .*quickjs' <<<"$about" || fail "yt-dlp does not find its JavaScript engine: $(tail -n 12 <<<"$about")"
# yt-dlp takes Deno first where Alpine has it, so both must run for an ordinary user in a read-only container.
got=$(docker exec grooly qjs -e 'console.log(6*7)' 2>&1 || true)
[ "$got" = 42 ] || fail "QuickJS does not run: $got"
if docker exec grooly sh -c 'command -v deno' >/dev/null; then
  got=$(docker exec -i -e DENO_DIR=/data/downloads/cache/deno -e NO_COLOR=1 grooly deno run --no-prompt - <<<'console.log(6*7)' 2>&1 || true)
  [ "$got" = 42 ] || fail "Deno does not run: $got"
fi
got=$(call "$at/downloads")
jq -e '.on and .ready and (.version | test("^20[0-9][0-9][.]"))' >/dev/null <<<"$got" || fail "downloads are not ready, or not on at first: $got"
call "$at/server" | jq -e .linkSongs >/dev/null || fail "links are not listed at first"
jq -e '.problem == ""' >/dev/null <<<"$got" || fail "songs could not be downloaded into the music folder: $got"
call -X PUT -d '{"on":false}' "$at/downloads" >/dev/null
ok "has all that downloads need, has them on at first, and may write to the music folder"

begin=$(date +%s)
dc stop --timeout 30
[ $(($(date +%s) - begin)) -lt 25 ] && [ "$(docker inspect -f '{{.State.ExitCode}}' grooly)" = 0 ] || fail "it did not stop properly"
dc up -d --force-recreate
healthy
[ "$(call "$at/songs?limit=5" | jq -r '.[0].id')" = "$song" ] || fail "the library was lost"
call "$at/downloads" | jq -e '.on == false' >/dev/null || fail "downloads that were switched off came back on"
password=$(docker exec grooly grooly -reset-password Test | sed -n 's/^New password for Test: //p')
[ -n "$password" ] || fail "no new password"
ok "stops cleanly, and a new container keeps accounts, library and settings"

# As the documentation says to: the files beside a .env that names them.
mkdir "$work/host" "$work/downloads" && chmod 777 "$work/downloads"
cp compose.yaml compose.host.yaml compose.downloads.yaml "$work/host/"
printf '%s\n' "COMPOSE_FILE=compose.yaml:compose.host.yaml:compose.downloads.yaml" "DOWNLOADS=$work/downloads" "MUSIC_READ_ONLY=true" > "$work/host/.env"
there=$((PORT + 1))
(cd "$work/host" && PORT=$there docker compose up -d --force-recreate)
healthy
[ "$(docker inspect -f '{{.HostConfig.NetworkMode}}' grooly)" = host ] || fail "it is not on the computer's network"
at=http://127.0.0.1:$there/api/v1
# The new password ended the earlier sign-in.
token=
token=$(call -d "{\"name\":\"Test\",\"password\":\"$password\"}" "$at/signin" | jq -r .token)
[ -n "$token" ] && [ "$token" != null ] || fail "it does not answer on the chosen port, or the new password does not work"
[ "$(call "$at/songs?limit=5" | jq -r '.[0].id')" = "$song" ] || fail "the library was lost on the computer's network"
call "$at/speakers" | jq -e '.speakers | type == "array"' >/dev/null || fail "no list of speakers"
ok "runs on the computer's network, on the port that was chosen"

docker exec grooly sh -c 'touch /music/x 2>/dev/null' && fail "it can write to music that is read-only"
got=$(call -X PUT -d '{"on":true}' "$at/downloads") # it looks at the folder only while downloads are on
jq -e '.problem | contains("MUSIC_READ_ONLY=false")' >/dev/null <<<"$got" || fail "it does not say that the music folder is read-only: $got"
got=$(call -X PUT -d '{"on":true,"apart":"/downloads"}' "$at/downloads")
jq -e '.on and .problem == "" and .names == "artist" and .tree == "none"' >/dev/null <<<"$got" || fail "the downloads folder does not work: $got"
call -X PUT -d '{"on":false}' "$at/downloads" >/dev/null
ok "keeps downloaded songs in a folder of their own, while music that is read-only stays so"
echo "All good. $(docker image inspect -f '{{.Size}}' "$image" | awk '{printf "Image size: %.0f MB", $1 / 1e6}')"
