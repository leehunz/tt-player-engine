"""Loads the finished library and plays small generated files with it.

Usage: python3 smoke_test.py <path to libmpv>

It covers what TT Player relies on, so a component update that silently drops a decoder,
a protocol or a filter fails here and not on a user's machine.
"""

import ctypes as c
import faulthandler
import json
import os
import struct
import sys
import tempfile
import time

# Subtitle decoders are not in mpv's list. check.sh looks them up in the FFmpeg configuration.
DECODERS = (
    "h264 hevc vvc av1 vp8 vp9 mpeg1video mpeg2video mpeg4 msmpeg4v3 wmv3 vc1 theora prores mjpeg rv40 flv1 "
    "aac aac_latm ac3 eac3 dts truehd mp3 opus vorbis flac alac wmav2 ape cook pcm_s16le amr_nb amr_wb png"
).split()
DEMUXERS = "matroska mov avi mpegts mpeg flv asf ogg rm wav flac mp3 aac hls dash rtsp srt ass lavfi".split()
PROTOCOLS = "file http https rtsp rtmp rtmps udp".split()
VIDEO_FILTERS = ["hflip", "vflip", "atadenoise", "bwdif"]
AUDIO_FILTERS = ["equalizer=f=60:t=o:w=1:g=3", "highpass=f=90", "dynaudnorm=f=250:g=15:p=0.9"]

LOG_MESSAGE, END_FILE, PLAYBACK_RESTART = 2, 7, 21
WIDTH, HEIGHT, FRAMES = 320, 180, 25
RATE = 48000


class Event(c.Structure):
    _fields_ = [("id", c.c_int), ("error", c.c_int), ("userdata", c.c_uint64), ("data", c.c_void_p)]


class EndFile(c.Structure):
    _fields_ = [("reason", c.c_int), ("error", c.c_int)]


class LogMessage(c.Structure):
    _fields_ = [("prefix", c.c_char_p), ("level", c.c_char_p), ("text", c.c_char_p)]


def load(path):
    lib = c.CDLL(os.path.abspath(path))
    lib.mpv_create.restype = c.c_void_p
    lib.mpv_get_property_string.restype = c.c_void_p
    lib.mpv_error_string.restype = c.c_char_p
    lib.mpv_wait_event.restype = c.POINTER(Event)
    lib.mpv_wait_event.argtypes = [c.c_void_p, c.c_double]
    return lib


class Player:
    def __init__(self, lib, **options):
        self.lib = lib
        self.handle = c.c_void_p(lib.mpv_create())
        self.log = []
        for name, value in {"vo": "null", "ao": "null", "untimed": "yes", **options}.items():
            self.check(lib.mpv_set_option_string(self.handle, name.replace("_", "-").encode(), value.encode()), name)
        self.check(lib.mpv_initialize(self.handle), "initialize")
        lib.mpv_request_log_messages(self.handle, b"warn")

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.lib.mpv_terminate_destroy(self.handle)

    def check(self, code, what):
        if code < 0:
            raise RuntimeError(f"{what}: {self.lib.mpv_error_string(code).decode()}")

    def get(self, name):
        pointer = self.lib.mpv_get_property_string(self.handle, name.encode())
        if not pointer:
            raise RuntimeError(f"no value for {name}")
        value = c.string_at(pointer).decode()
        self.lib.mpv_free(c.c_void_p(pointer))
        return value

    def command(self, *args):
        self.check(self.lib.mpv_command(self.handle, (c.c_char_p * (len(args) + 1))(*map(str.encode, args), None)), args)

    def wait(self, wanted):
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            event = self.lib.mpv_wait_event(self.handle, 1.0).contents
            if event.id == LOG_MESSAGE:
                message = c.cast(event.data, c.POINTER(LogMessage)).contents
                self.log.append(message.text.decode(errors="replace").strip())
            elif event.id == END_FILE:
                error = c.cast(event.data, c.POINTER(EndFile)).contents.error
                if error < 0 or wanted != END_FILE:
                    raise RuntimeError(f"playback failed ({error}): {self.log}")
            if event.id == wanted:
                return
        raise RuntimeError(f"timed out: {self.log}")


def write_clip(path):
    """One second of grey video."""
    with open(path, "wb") as file:
        file.write(f"YUV4MPEG2 W{WIDTH} H{HEIGHT} F{FRAMES}:1 Ip A1:1 C420jpeg\n".encode())
        for _ in range(FRAMES):
            file.write(b"FRAME\n" + b"\x40" * (WIDTH * HEIGHT) + b"\x80" * (WIDTH * HEIGHT // 2))


def write_tone(path):
    """One second of a square wave."""
    samples = b"".join(struct.pack("<h", 8000 if i // 50 % 2 else -8000) for i in range(RATE))
    header = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(samples), b"WAVE", b"fmt ", 16, 1, 1, RATE, RATE * 2, 2, 16, b"data", len(samples))
    with open(path, "wb") as file:
        file.write(header + samples)


def check_features(lib):
    with Player(lib) as player:
        print(f"   {player.get('mpv-version')}, FFmpeg {player.get('ffmpeg-version')}")
        decoders = {entry["codec"] for entry in json.loads(player.get("decoder-list"))}
        demuxers = set(player.get("demuxer-lavf-list").split(","))
        protocols = set(player.get("protocol-list").split(","))
    missing = [*(set(DECODERS) - decoders), *(set(DEMUXERS) - demuxers), *(set(PROTOCOLS) - protocols)]
    if missing:
        raise RuntimeError(f"missing: {sorted(missing)}")


def check_filters(lib, clip, tone):
    for source, option, filters in ((clip, "vf", VIDEO_FILTERS), (tone, "af", AUDIO_FILTERS)):
        for graph in filters:
            with Player(lib, **{option: f"lavfi=[{graph}]"}) as player:
                player.command("loadfile", source)
                player.wait(END_FILE)


def check_subtitles(lib, folder, clip):
    """A screenshot with a subtitle has to differ from one without it."""
    subtitle = os.path.join(folder, "line.srt")
    with open(subtitle, "w", encoding="utf-8") as file:
        file.write("1\n00:00:00,000 --> 00:00:09,000\nTT Player 자막\n")
    pictures = []
    for visible in ("yes", "no"):
        picture = os.path.join(folder, f"{visible}.png")
        with Player(lib, pause="yes", sub_files=subtitle, sub_visibility=visible) as player:
            player.command("loadfile", clip)
            player.wait(PLAYBACK_RESTART)
            player.command("screenshot-to-file", picture, "subtitles")
        with open(picture, "rb") as file:
            pictures.append(file.read())
    if pictures[0] == pictures[1]:
        raise RuntimeError("the subtitle was not drawn")


def main():
    # A call into the library can block forever. Show where, and fail instead of waiting.
    faulthandler.dump_traceback_later(300, exit=True)
    lib = load(sys.argv[1])
    check_features(lib)
    with tempfile.TemporaryDirectory() as folder:
        clip, tone = os.path.join(folder, "clip.y4m"), os.path.join(folder, "tone.wav")
        write_clip(clip)
        write_tone(tone)
        check_filters(lib, clip, tone)
        check_subtitles(lib, folder, clip)


if __name__ == "__main__":
    main()
