"""Codex: pin accepted farewell WAVs outside the sidecar's expiring spool.

No model/voice changes or historical data access. Files are refreshed atomically
each session; old disk content is never implicitly trusted as the current voice.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import uuid
import wave


MOUTH_SUFFIX = ".mouth.json"  # written by the voice service next to each WAV


def wav_info(path: Path) -> dict:
    try:
        stream = wave.open(str(path), 'rb')
    except (wave.Error, EOFError) as exc:
        raise ValueError('Invalid farewell WAV') from exc
    with stream as wav:
        frames, rate = wav.getnframes(), wav.getframerate()
        width, channels = wav.getsampwidth(), wav.getnchannels()
        if frames <= 0 or rate <= 0 or frames > rate * 30 or channels not in (1, 2) or width not in (1, 2):
            raise ValueError('Unsupported or empty farewell WAV')
        if len(wav.readframes(frames)) != frames * channels * width:
            raise ValueError('Truncated farewell WAV')
    return {'audioPath':str(path), 'durationMs':round(frames * 1000 / rate), 'sampleRate':rate}


def pin_farewell(directory: Path, line: str, audio: dict) -> dict:
    source = Path(audio['audioPath'])
    wav_info(source)
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / (hashlib.sha256(line.encode('utf-8')).hexdigest()[:24] + '.wav')
    staging = directory / (target.stem + '.' + uuid.uuid4().hex + '.tmp')
    try:
        shutil.copyfile(source, staging)
        wav_info(staging)
        # The mouth timeline belongs to this exact recording; never keep a stale one.
        mouth, kept = source.with_suffix(MOUTH_SUFFIX), target.with_suffix(MOUTH_SUFFIX)
        if mouth != kept:
            kept.unlink(missing_ok=True)
        os.replace(staging, target)
        if mouth != kept and mouth.is_file() and mouth.stat().st_size <= 262144:
            shutil.copyfile(mouth, kept)
    finally:
        staging.unlink(missing_ok=True) # Only this call's generated temporary file.
    return wav_info(target)


class VoiceLines:
    """Short lines voiced ahead of time, kept across launches.

    The files belong to one voice. `signature` names the voice that made them;
    when the running sidecar reports another one, every old file is dropped.
    """

    def __init__(self, directory: Path) -> None:
        self.directory = directory
        self.manifest = directory / "manifest.json"
        self.signature = ""
        self.lines: dict[str, str] = {}
        try:
            saved = json.loads(self.manifest.read_text(encoding="utf-8"))
            self.signature = str(saved["signature"])
            self.lines = {str(k): str(v) for k, v in dict(saved["lines"]).items()
                          if re.fullmatch(r"[0-9a-f]{24}\.wav", str(v))}
        except (OSError, ValueError, KeyError, TypeError):
            pass

    def get(self, line: str) -> dict | None:
        name = self.lines.get(line)
        if name is None:
            return None
        try:
            return wav_info(self.directory / name)
        except (OSError, ValueError, EOFError):
            self.lines.pop(line, None)
            return None

    def adopt(self, signature: str) -> None:
        """Called once the sidecar says which voice is loaded."""
        if signature == self.signature:
            return
        for name in self.lines.values():
            (self.directory / name).unlink(missing_ok=True)
            (self.directory / name).with_suffix(MOUTH_SUFFIX).unlink(missing_ok=True)
        self.signature, self.lines = signature, {}
        self._save()

    def put(self, line: str, audio: dict) -> dict:
        info = pin_farewell(self.directory, line, audio)
        self.lines[line] = Path(info["audioPath"]).name
        self._save()
        return info

    def _save(self) -> None:
        self.directory.mkdir(parents=True, exist_ok=True)
        staging = self.manifest.with_suffix(".tmp")
        staging.write_text(json.dumps({"signature": self.signature, "lines": self.lines}, ensure_ascii=False, indent=1),
                           encoding="utf-8")
        os.replace(staging, self.manifest)
