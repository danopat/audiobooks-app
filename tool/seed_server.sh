#!/bin/bash
# Makes a few audiobooks out of plain tones and puts them on a fresh test
# server. Usage: seed_server.sh <server url> <folder> <folder as the server sees it>
set -euo pipefail
url=$1 books=$2 seen=$3

tone() { # file, seconds, pitch, title
  mkdir -p "$(dirname "$1")"
  ffmpeg -nostdin -loglevel error -y -f lavfi -i "sine=frequency=$3:duration=$2" \
    -metadata title="$4" -metadata album="$(basename "$(dirname "$1")" | sed "s/^Vol [0-9]* - //")" -ac 1 -b:a "${5:-32k}" "$1"
}
for i in 1 2 3 4 5; do
  tone "$books/Herman Melville/Moby-Dick/0$i.mp3" 300 $((200 + i * 60)) "Chapter $i"
done
tone "$books/A. Conan Doyle/Sherlock Holmes/Vol 1 - A Study in Scarlet/01.mp3" 240 300 "One"
tone "$books/A. Conan Doyle/Sherlock Holmes/Vol 2 - The Sign of the Four/01.mp3" 240 350 "One"
for i in 1 2; do
  tone "$books/Bram Stoker/Dracula/0$i.mp3" 2400 $((300 + i * 50)) "Part $i" 128k
done

for _ in $(seq 60); do curl -sf "$url/status" > /dev/null && break; sleep 1; done
json=(-H 'content-type: application/json')
curl -sf "$url/init" "${json[@]}" -d '{"newRoot":{"username":"root","password":"testpass"}}' > /dev/null
token=$(curl -sf "$url/login" -H 'x-return-tokens: true' "${json[@]}" \
  -d '{"username":"root","password":"testpass"}' | jq -r .user.accessToken)
auth=(-H "authorization: Bearer $token")
library=$(curl -sf "$url/api/libraries" "${auth[@]}" "${json[@]}" \
  -d "{\"name\":\"Audiobooks\",\"folders\":[{\"fullPath\":\"$seen\"}],\"mediaType\":\"book\"}" | jq -r .id)
curl -sf -X POST "$url/api/libraries/$library/scan" "${auth[@]}" > /dev/null
for _ in $(seq 60); do
  n=$(curl -sf "$url/api/libraries/$library/items?minified=1&limit=0" "${auth[@]}" | jq '.results | length')
  [ "$n" = 4 ] && echo "Server has $n books" && exit 0
  sleep 1
done
echo "The server found $n books instead of 4" >&2
exit 1
