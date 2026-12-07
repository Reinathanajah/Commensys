"""Video codec detection, O(1) image header parsing, and FFmpeg video optimization."""

from __future__ import annotations

from dataclasses import dataclass
import json
import logging
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
from typing import Any

_LOGGER = logging.getLogger("commencys.media.video")
_FFMPEG_CACHE: tuple[str | None, str | None] | None = None

VIDEO_EXTENSIONS: dict[str, str] = {
    "video/mp4": ".mp4",
    "video/quicktime": ".mov",
    "video/x-m4v": ".m4v",
    "video/3gpp": ".3gp",
    "video/webm": ".webm",
    "video/x-matroska": ".mkv",
}

_ISOBMFF_BOXES = (b"ftyp", b"moov", b"mdat", b"wide", b"free")
_VIDEO_TRACK_HINTS = (b"vide", b"V_VP8", b"V_VP9", b"V_MPEG", b"V_AV1", b"avc1", b"hvc1", b"hev1", b"vp09")


def canonical_video_mime(mime_type: str) -> str:
    lowered = mime_type.strip().lower().split(";", 1)[0].strip()
    if lowered in {"video/mp4v-es", "video/h264"}:
        return "video/mp4"
    return lowered


def matches_video_magic(data: bytes, mime_type: str) -> bool:
    if len(data) < 12:
        return False
    if mime_type in {"video/webm", "video/x-matroska"}:
        return data.startswith(b"\x1a\x45\xdf\xa3")
    if mime_type in {"video/mp4", "video/quicktime", "video/x-m4v", "video/3gpp"}:
        return data[4:8] in _ISOBMFF_BOXES
    return False


def infer_ebml_or_isobmff_mime(header: bytes, fallback_mime: str) -> str:
    """Disambiguate .webm / .mp4 files on disk between video/* and audio/*."""
    head = header[:8192]
    if head.startswith(b"\x1a\x45\xdf\xa3"):
        return "video/webm" if any(hint in head for hint in _VIDEO_TRACK_HINTS) else fallback_mime
    if len(head) >= 12 and head[4:8] in _ISOBMFF_BOXES:
        return "video/mp4" if any(hint in head for hint in _VIDEO_TRACK_HINTS) else fallback_mime
    return fallback_mime


def parse_jpeg_dimensions(data: bytes) -> tuple[int | None, int | None]:
    idx, limit = 2, min(len(data), 65536)
    while idx + 4 <= limit:
        if data[idx] != 0xFF:
            idx += 1
            continue
        while idx < limit and data[idx] == 0xFF:
            idx += 1
        if idx >= limit:
            break
        marker = data[idx]
        idx += 1
        if marker in (0xD8, 0xD9, 0x00) or 0xD0 <= marker <= 0xD7:
            continue
        if idx + 2 > limit:
            break
        seg_len = int.from_bytes(data[idx : idx + 2], "big")
        if marker in (0xC0, 0xC1, 0xC2, 0xC3) and idx + 7 <= limit:
            h, w = struct.unpack(">HH", data[idx + 3 : idx + 7])
            return w, h
        if seg_len < 2:
            break
        idx += seg_len
    return None, None


def extract_photo_metadata(raw_bytes: bytes, mime_type: str) -> dict[str, Any]:
    """Read image width/height from PNG/JPEG/WebP binary headers in O(1) without Pillow."""
    width: int | None = None
    height: int | None = None
    if len(raw_bytes) >= 24 and raw_bytes.startswith(b"\x89PNG\r\n\x1a\n") and raw_bytes[12:16] == b"IHDR":
        width, height = struct.unpack(">II", raw_bytes[16:24])
    elif len(raw_bytes) >= 30 and raw_bytes[:4] == b"RIFF" and raw_bytes[8:12] == b"WEBP":
        chunk = raw_bytes[12:16]
        if chunk == b"VP8X" and len(raw_bytes) >= 30:
            width, height = (
                1 + int.from_bytes(raw_bytes[24:27], "little"),
                1 + int.from_bytes(raw_bytes[27:30], "little"),
            )
        elif chunk == b"VP8L" and len(raw_bytes) >= 25:
            bits = int.from_bytes(raw_bytes[21:25], "little")
            width, height = (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
        elif chunk == b"VP8 " and len(raw_bytes) >= 30:
            width = struct.unpack("<H", raw_bytes[26:28])[0] & 0x3FFF
            height = struct.unpack("<H", raw_bytes[28:30])[0] & 0x3FFF
    elif len(raw_bytes) >= 4 and raw_bytes[:2] == b"\xff\xd8":
        width, height = parse_jpeg_dimensions(raw_bytes)
    return {"mime_type": mime_type, "size_bytes": len(raw_bytes), "width": width, "height": height}


@dataclass(frozen=True)
class VideoOptimizeResult:
    data: bytes
    mime_type: str
    extension: str
    width: int | None = None
    height: int | None = None
    duration_s: float | None = None
    optimized: bool = False
    method: str = "passthrough"


@dataclass(frozen=True)
class _VideoProbeMeta:
    width: int | None = None
    height: int | None = None
    duration_s: float | None = None


def resolve_ffmpeg_binaries() -> tuple[str | None, str | None]:
    global _FFMPEG_CACHE
    if _FFMPEG_CACHE is not None:
        return _FFMPEG_CACHE
    ffmpeg_path = os.environ.get("FFMPEG_PATH", "").strip() or shutil.which("ffmpeg")
    ffprobe_path = os.environ.get("FFPROBE_PATH", "").strip() or shutil.which("ffprobe")
    if (not ffmpeg_path or not ffprobe_path) and os.name == "nt":
        local_app = os.environ.get("LOCALAPPDATA", "")
        winget_dir = Path(local_app) / "Microsoft" / "WinGet" / "Packages" if local_app else None
        if winget_dir and winget_dir.is_dir():
            for pkg in winget_dir.glob("Gyan.FFmpeg*"):
                for exe in pkg.rglob("ffmpeg.exe"):
                    ffmpeg_path = ffmpeg_path or str(exe)
                    probe = exe.with_name("ffprobe.exe")
                    if probe.is_file():
                        ffprobe_path = ffprobe_path or str(probe)
                    break
    _FFMPEG_CACHE = (ffmpeg_path, ffprobe_path)
    return _FFMPEG_CACHE


def _probe_video(ffprobe_path: str | None, file_path: Path) -> _VideoProbeMeta:
    if not ffprobe_path:
        return _VideoProbeMeta()
    try:
        res = subprocess.run(  # noqa: S603
            [ffprobe_path, "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", str(file_path)],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
        if res.returncode != 0 or not res.stdout.strip():
            return _VideoProbeMeta()
        info: dict[str, Any] = json.loads(res.stdout)
        streams = info.get("streams") or []
        v_stream: dict[str, Any] = next(
            (s for s in streams if isinstance(s, dict) and s.get("codec_type") == "video"), {}
        )
        raw_fmt = info.get("format")
        fmt: dict[str, Any] = raw_fmt if isinstance(raw_fmt, dict) else {}
        raw_dur = v_stream.get("duration") or fmt.get("duration")
        dur = round(float(raw_dur), 3) if raw_dur is not None else None
        w = int(v_stream["width"]) if v_stream.get("width") else None
        h = int(v_stream["height"]) if v_stream.get("height") else None
        return _VideoProbeMeta(width=w, height=h, duration_s=dur if dur and dur > 0 else None)
    except (subprocess.SubprocessError, OSError, ValueError, TypeError, KeyError) as exc:
        _LOGGER.debug("ffprobe metadata probe skipped: %s", type(exc).__name__)
        return _VideoProbeMeta()


def _vf_rotation(rotation_deg: int | None) -> str | None:
    deg = (rotation_deg or 0) % 360
    return {90: "transpose=1", 180: "transpose=2,transpose=2", 270: "transpose=2"}.get(deg)


def optimize_or_trim_video(
    raw_bytes: bytes,
    *,
    mime_type: str,
    extension: str,
    trim_start_s: float | None = None,
    trim_end_s: float | None = None,
    rotation_deg: int | None = None,
) -> VideoOptimizeResult:
    ffmpeg_path, ffprobe_path = resolve_ffmpeg_binaries()
    has_trim = (
        trim_start_s is not None
        and trim_end_s is not None
        and trim_end_s > trim_start_s
        and (trim_start_s > 0.05 or trim_end_s > 0.0)
    )
    vf_rot = _vf_rotation(rotation_deg)
    if not ffmpeg_path:
        return VideoOptimizeResult(
            data=raw_bytes, mime_type=mime_type, extension=extension, optimized=False, method="passthrough"
        )
    try:
        with tempfile.TemporaryDirectory(prefix="commensys_vid_") as tmp:
            tmp_dir = Path(tmp)
            in_path = tmp_dir / f"in{extension}"
            in_path.write_bytes(raw_bytes)
            meta = _probe_video(ffprobe_path, in_path)
            is_webm = mime_type == "video/webm"
            out_ext = ".webm" if is_webm and not vf_rot else ".mp4"
            out_mime = "video/webm" if out_ext == ".webm" else "video/mp4"
            out_path = tmp_dir / f"out{out_ext}"
            args = [ffmpeg_path, "-y"]
            if trim_start_s is not None and trim_start_s > 0.02:
                args += ["-ss", f"{trim_start_s:.3f}"]
            if has_trim and trim_end_s is not None and trim_end_s > 0.05:
                args += ["-to", f"{trim_end_s:.3f}"]
            args += ["-i", str(in_path)]
            if vf_rot:
                args += ["-vf", vf_rot]
            if out_ext == ".webm":
                args += [
                    "-c:v",
                    "libvpx-vp9",
                    "-crf",
                    "24",
                    "-b:v",
                    "0",
                    "-row-mt",
                    "1",
                    "-c:a",
                    "libopus",
                    "-b:a",
                    "96k",
                    str(out_path),
                ]
            else:
                args += [
                    "-c:v",
                    "libx264",
                    "-preset",
                    "veryfast",
                    "-crf",
                    "22",
                    "-pix_fmt",
                    "yuv420p",
                    "-movflags",
                    "+faststart",
                    "-c:a",
                    "aac",
                    "-b:a",
                    "128k",
                    str(out_path),
                ]
            subprocess.run(args, capture_output=True, timeout=45, check=False)  # noqa: S603
            if out_path.is_file() and out_path.stat().st_size > 0:
                encoded = out_path.read_bytes()
                if has_trim or vf_rot or len(encoded) < len(raw_bytes):
                    out_meta = _probe_video(ffprobe_path, out_path)
                    return VideoOptimizeResult(
                        data=encoded,
                        mime_type=out_mime,
                        extension=out_ext,
                        width=out_meta.width if out_meta.width is not None else meta.width,
                        height=out_meta.height if out_meta.height is not None else meta.height,
                        duration_s=out_meta.duration_s if out_meta.duration_s is not None else meta.duration_s,
                        optimized=True,
                        method="ffmpeg_trim" if has_trim else "ffmpeg_faststart",
                    )
            return VideoOptimizeResult(
                data=raw_bytes,
                mime_type=mime_type,
                extension=extension,
                width=meta.width,
                height=meta.height,
                duration_s=meta.duration_s,
                optimized=False,
                method="ffprobe_passthrough",
            )
    except (subprocess.SubprocessError, OSError, ValueError, TypeError) as exc:
        _LOGGER.warning("Video optimization failed; falling back to passthrough: %s", type(exc).__name__)
        return VideoOptimizeResult(
            data=raw_bytes, mime_type=mime_type, extension=extension, optimized=False, method="passthrough"
        )
