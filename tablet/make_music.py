"""Writes the exhibit's background music: an original, calm piece (soft piano-like notes over slow warm
chords, D major), 48 s, made to loop without a seam.  python3 tablet/make_music.py  (needs numpy, ffmpeg)
Output: assets/sounds/music.wav (MATLAB game) and tablet/sounds/music.mp3 (tablet page)."""
import os, subprocess, wave
import numpy as np

FS = 22050
BAR = 6.0                                   # seconds per chord
# chord roots and tones as MIDI notes: Dmaj7, Bm7, Gmaj7, A6, Dmaj7/F#, Em9, Gmaj7, Asus4
CHORDS = [(50, [62, 66, 69, 73]), (47, [59, 62, 66, 69]), (43, [59, 62, 66, 71]), (45, [57, 61, 64, 66]),
          (42, [57, 62, 66, 73]), (40, [59, 62, 66, 67]), (43, [55, 59, 62, 66]), (45, [57, 62, 64, 69])]
N = int(FS * BAR * len(CHORDS))
out = np.zeros(N)
rng = np.random.default_rng(7)


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def note(m, start, vel, length=5.0):
    """A soft piano-like tone: a few harmonics that die away, higher ones faster. Wraps around the end."""
    t = np.arange(int(FS * length)) / FS
    f = hz(m)
    y = np.zeros_like(t)
    for k, amp in enumerate([1.0, 0.42, 0.18, 0.07, 0.03], start=1):
        y += amp * np.sin(2 * np.pi * f * k * (1 + 0.0004 * k * k) * t) * np.exp(-t * (0.55 + 0.45 * k))
    y *= np.minimum(1, t / 0.012) * vel                      # soft attack
    idx = (int(start * FS) + np.arange(len(y))) % N
    np.add.at(out, idx, y)


def pad(m, start, vel, length):
    """A quiet held tone under the chord, fading in and out."""
    t = np.arange(int(FS * length)) / FS
    env = np.sin(np.pi * t / length) ** 2
    y = (np.sin(2 * np.pi * hz(m) * t) + 0.3 * np.sin(2 * np.pi * hz(m) * 2.002 * t)) * env * vel
    idx = (int(start * FS) + np.arange(len(y))) % N
    np.add.at(out, idx, y)


for i, (root, tones) in enumerate(CHORDS):
    t0 = i * BAR
    pad(root, t0 - 0.5, 0.10, BAR + 1.5)
    pad(root + 7, t0 - 0.5, 0.05, BAR + 1.5)
    note(root, t0, 0.30, 6.0)
    # a slow, sparse broken chord, then one or two high notes that answer it
    order = [0, 2, 1, 3] if i % 2 == 0 else [1, 0, 3, 2]
    for j, k in enumerate(order):
        note(tones[k], t0 + 0.75 + j * 0.75 + rng.uniform(-0.03, 0.03), 0.22 + 0.05 * rng.random())
    note(tones[rng.integers(2, 4)] + 12, t0 + 4.2 + rng.uniform(-0.05, 0.05), 0.16)
    if i % 2 == 1:
        note(tones[0] + 12, t0 + 5.1, 0.12)

# a simple room: a few feedback echoes (wrapping, so the loop stays seamless)
wet = np.zeros(N)
for delay, gain in [(0.113, 0.35), (0.197, 0.28), (0.311, 0.22), (0.467, 0.17), (0.709, 0.12)]:
    wet += gain * np.roll(out, int(delay * FS))
for delay, gain in [(0.83, 0.3), (1.31, 0.2)]:
    wet += gain * np.roll(wet, int(delay * FS))
mix = out + 0.6 * wet
# gentle low-pass so nothing is sharp
k = np.exp(-np.arange(24) / 5.0); k /= k.sum()
mix = np.convolve(np.concatenate([mix[-24:], mix]), k, mode="full")[24:24 + N]
mix = 0.85 * mix / np.max(np.abs(mix))

here = os.path.dirname(os.path.abspath(__file__))
wav = os.path.join(here, "..", "assets", "sounds", "music.wav")
with wave.open(wav, "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(FS)
    w.writeframes((mix * 32767).astype("<i2").tobytes())
subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-ac", "1", "-ar", "22050", "-b:a", "32k",
                os.path.join(here, "sounds", "music.mp3")], check=True)
print("music: %.0f s" % (N / FS))
