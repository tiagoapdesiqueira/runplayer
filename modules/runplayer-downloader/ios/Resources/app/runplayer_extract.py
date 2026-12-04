"""Resolve a public media URL to an iOS-playable audio stream.

Python only performs extraction. Swift owns the file transfer and tagging so the
iOS build does not need subprocesses or FFmpeg.
"""
import json
import os
import tempfile

import yt_dlp
from yt_dlp.utils import DownloadError, ExtractorError, UnsupportedError

_FORMAT = (
    "bestaudio[protocol^=http][ext=m4a]/"
    "bestaudio[protocol^=http][acodec^=mp4a]"
)


def _error(kind, detail):
    return json.dumps({"ok": False, "error_kind": kind, "detail": str(detail)})


def _options():
    return {
        "quiet": True,
        "no_warnings": True,
        "skip_download": True,
        "noplaylist": True,
        "format": _FORMAT,
        "socket_timeout": 15,
        "extractor_retries": 2,
        "cachedir": os.path.join(tempfile.gettempdir(), "runplayer-yt-dlp-cache"),
    }


def _payload(info):
    if info.get("_type") == "playlist":
        entries = info.get("entries") or []
        if not entries:
            return _error("unsupported", "nenhuma mídia encontrada")
        info = entries[0]

    media_url = info.get("url")
    if not media_url:
        return _error("format", "nenhum áudio M4A/AAC compatível foi encontrado")

    return json.dumps({
        "ok": True,
        "title": info.get("title") or "",
        "track": info.get("track") or "",
        "artist": info.get("artist") or info.get("creator") or "",
        "uploader": info.get("uploader") or info.get("channel") or "",
        "thumbnail": info.get("thumbnail") or "",
        "duration": info.get("duration"),
        "media": {
            "url": media_url,
            "headers": info.get("http_headers") or {},
            "ext": info.get("ext") or "m4a",
            "filesize": info.get("filesize") or info.get("filesize_approx"),
        },
    })


def resolve(url):
    try:
        with yt_dlp.YoutubeDL(_options()) as ydl:
            return _payload(ydl.extract_info(url, download=False))
    except UnsupportedError as exc:
        return _error("unsupported", exc)
    except (DownloadError, ExtractorError) as exc:
        text = str(exc).lower()
        if "sign in" in text or "cookies" in text or "age" in text:
            return _error("authentication", exc)
        if "requested format" in text:
            return _error("format", exc)
        return _error("network", exc)
    except Exception as exc:
        return _error("runtime", exc)


try:
    import runplayer_youtube_jsc  # noqa: F401
except Exception:
    pass
