"""A second recogniser that hears the same recitation independently.

One recogniser cannot tell its own mishearing from the reciter's mistake. Two
that were built differently rarely mishear the same letter the same way, but
both hear a mistake that was really made. That is what this one is for (see
second_opinion): it does not replace the main recogniser or follow the voice.

HisnLabs Tajweed v2: 23 MB, Apache-2.0, a Whisper-base encoder that writes the
same phonetic script as the main recogniser. About 0.05 s of work per second of
audio on a laptop CPU.
"""
from __future__ import annotations

import hashlib
import json
import logging
from functools import lru_cache
from pathlib import Path

import librosa
import numpy as np

from . import held_sounds, letter_evidence

MODEL_DIR = Path(__file__).resolve().parent.parent / "models_cache" / "hisnlabs-tajweed-v2"
MODEL_ID = "hisnlabs-tajweed-v2-int8"
SAMPLE_RATE = 16000
MAX_SECONDS = 28.9                       # the model reads at most 30 s at once
_EDGE = np.zeros(int(0.4 * SAMPLE_RATE), dtype=np.float32)   # its training clips begin and end in silence
EDGE_FRAMES = len(_EDGE) // 320            # that silence in `listen`'s frames of 20 ms
_AROUND = 5                              # frames of that silence hear_within keeps at each end
_N_FFT, _HOP, _MELS = 400, 160, 80

# Two inner layers of its encoder, which qaida_letters reads: the last, and one
# half way, where a sound is less mixed with what the model expects around it.
_INNER = ("/layer_norm/LayerNormalization_output_0", "/layers.3/Add_1_output_0")


def _field(number: int, data: bytes) -> bytes:
    """One length-delimited protobuf field."""
    size, length = b"", len(data)
    while True:
        size += bytes([length & 127 | (128 if length > 127 else 0)])
        length >>= 7
        if not length:
            return bytes([number << 3 | 2]) + size + data


def _with_inner_layers(model: bytes) -> bytes:
    """The same model, its _INNER layers named as outputs too. Protobuf merges a
    message appended to another, so the model itself is not rewritten:
    ModelProto.graph is field 7, GraphProto.output 12, ValueInfoProto.name 1."""
    return model + b"".join(_field(7, _field(12, _field(1, name.encode()))) for name in _INNER)


@lru_cache(maxsize=1)
def _mel_filters() -> np.ndarray:
    return librosa.filters.mel(sr=SAMPLE_RATE, n_fft=_N_FFT, n_mels=_MELS)


def log_mel(samples: np.ndarray) -> np.ndarray:
    """Whisper's log-mel spectrogram, without its padding to 30 s."""
    spectrum = librosa.stft(samples, n_fft=_N_FFT, hop_length=_HOP, window="hann",
                            center=True, pad_mode="reflect")[:, :-1]
    mel = np.log10(np.maximum(_mel_filters() @ (np.abs(spectrum) ** 2), 1e-10))
    mel = (np.maximum(mel, mel.max() - 8.0) + 4.0) / 4.0
    return mel[:, :mel.shape[1] // 2 * 2].astype(np.float32)


class SecondListener:
    def __init__(self, model_dir: Path = MODEL_DIR, threads: int = 2):
        import onnxruntime as ort
        meta = json.loads((model_dir / "config.json").read_text(encoding="utf-8"))
        self._symbols = [""] + meta["phonemes"]
        self._riwaya = np.array([meta["riwayat"].index("hafs")], np.int64)
        options = ort.SessionOptions()
        options.intra_op_num_threads = threads
        options.inter_op_num_threads = 1
        self._session = ort.InferenceSession(_with_inner_layers((model_dir / "model-int8.onnx").read_bytes()), options,
                                             providers=["CPUExecutionProvider"])

    def hear(self, samples: np.ndarray) -> tuple[np.ndarray, list[held_sounds.Run]]:
        """What this recogniser hears in a 16 kHz mono clip of at most MAX_SECONDS:
        frames x (blank + letter_evidence.UNITS) as probabilities, and the sounds
        it would write down, with their times."""
        if len(samples) > MAX_SECONDS * SAMPLE_RATE:
            raise ValueError(f"at most {MAX_SECONDS} s at a time")
        clip = np.concatenate([_EDGE, samples.astype(np.float32), _EDGE])
        scores = self._session.run(["logprobs"], {"mel": log_mel(clip)[None], "riwaya": self._riwaya})[0][0]
        return (letter_evidence.fold(scores, self._symbols),
                held_sounds.runs(scores, self._symbols, offset=len(_EDGE) // int(held_sounds.FRAME_SEC * SAMPLE_RATE)))

    def hear_within(self, samples: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        """The probabilities of each frame of the clip itself, and its _INNER layers there."""
        if len(samples) > MAX_SECONDS * SAMPLE_RATE:
            raise ValueError(f"at most {MAX_SECONDS} s at a time")
        clip = np.concatenate([_EDGE, samples.astype(np.float32), _EDGE])
        scores, *inner = self._session.run(["logprobs", *_INNER], {"mel": log_mel(clip)[None], "riwaya": self._riwaya})
        frame = int(held_sounds.FRAME_SEC * SAMPLE_RATE)
        first = len(_EDGE) // frame - _AROUND
        last = len(_EDGE) // frame + -(-len(samples) // frame) + _AROUND
        return (letter_evidence.fold(scores[0], self._symbols)[first:last],
                np.concatenate([layer[0, first:last] for layer in inner], axis=1))

    def listen(self, samples: np.ndarray) -> np.ndarray:
        """The probabilities alone."""
        return self.hear(samples)[0]


class Remembering:
    """A listener that answers at once for a clip it has heard before, so that a
    long recitation can be listened to while it is still going on."""

    def __init__(self, listener: SecondListener):
        self._listener = listener
        self._heard: dict[bytes, tuple] = {}

    def hear(self, samples: np.ndarray) -> tuple[np.ndarray, list[held_sounds.Run]]:
        key = hashlib.blake2b(np.ascontiguousarray(samples).tobytes(), digest_size=16).digest()
        if key not in self._heard:
            self._heard[key] = self._listener.hear(samples)
        return self._heard[key]


def load() -> SecondListener | None:
    """The listener, or None where its model or onnxruntime is not installed:
    the app then judges with the main recogniser alone, as it did before."""
    try:
        return SecondListener()
    except Exception as exc:                      # a missing extra must not stop the server
        logging.getLogger(__name__).warning("No second opinion on this server: %s", exc)
        return None
