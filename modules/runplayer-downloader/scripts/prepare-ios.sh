#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IOS="$ROOT/ios"
VENDOR="$IOS/vendor"
RESOURCES="$IOS/Resources"
APP_PACKAGES="$RESOURCES/app_packages"
PYTHON_TAG="3.13-b14"
PYTHON_ASSET="Python-3.13-iOS-support.b14.tar.gz"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
CURL_RETRY=(--retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 30)

mkdir -p "$VENDOR" "$RESOURCES/app"

if [ ! -d "$VENDOR/Python.xcframework" ]; then
  echo "Baixando CPython para iOS..."
  curl "${CURL_RETRY[@]}" -fL "https://github.com/beeware/Python-Apple-support/releases/download/$PYTHON_TAG/$PYTHON_ASSET" \
    -o "$WORK/python.tar.gz"
  tar -xzf "$WORK/python.tar.gz" -C "$WORK"
  cp -R "$WORK/Python.xcframework" "$VENDOR/"
fi

echo "Preparando a versão atual do yt-dlp..."
curl "${CURL_RETRY[@]}" -fsSL -H "User-Agent: RunPlayer/1.0" \
  "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest" \
  -o "$WORK/release.json"

python3 - "$WORK/release.json" "$WORK/release-info.txt" <<'PY'
import json, sys
release = json.load(open(sys.argv[1], encoding="utf-8"))
asset = next(a for a in release["assets"] if a["name"] == "yt-dlp")
with open(sys.argv[2], "w", encoding="utf-8") as out:
    out.write(release["tag_name"] + "\n" + asset["browser_download_url"] + "\n")
PY

YTDLP_VERSION="$(sed -n '1p' "$WORK/release-info.txt")"
YTDLP_URL="$(sed -n '2p' "$WORK/release-info.txt")"
curl "${CURL_RETRY[@]}" -fL -H "User-Agent: RunPlayer/1.0" "$YTDLP_URL" -o "$WORK/yt-dlp.pyz"

case "$APP_PACKAGES" in
  "$ROOT"/*) rm -rf "$APP_PACKAGES" ;;
  *) echo "Caminho de app_packages inválido: $APP_PACKAGES" >&2; exit 1 ;;
esac
mkdir -p "$APP_PACKAGES"
python3 - "$WORK/yt-dlp.pyz" "$APP_PACKAGES" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    archive.extractall(sys.argv[2])
PY

printf '%s\n' "$YTDLP_VERSION" > "$RESOURCES/app/yt-dlp-version.txt"
curl "${CURL_RETRY[@]}" -fL "https://curl.se/ca/cacert.pem" -o "$RESOURCES/app/cacert.pem"
echo "yt-dlp $YTDLP_VERSION e Python $PYTHON_TAG preparados."
