"""Ekran testleri için ritimli, telifsiz kısa şarkılar üretir (yalnızca standart kütüphane)."""
import math, struct, subprocess, sys, wave, os

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
RATE = 22050


def song(name, bpm, root, minor, seconds, title_ext="m4a"):
    beat = 60 / bpm
    chords = [0, 5, 7, 0] if not minor else [0, 8, 3, 10]
    third = 3 if minor else 4
    data = bytearray()
    phase = [0.0] * 4
    for i in range(int(seconds * RATE)):
        t = i / RATE
        b = t / beat
        c = chords[int(b / 4) % 4]
        in_beat = (b % 1) * beat
        kick = math.sin(2 * math.pi * (50 * in_beat + 60 * (1 - math.exp(-in_beat * 30)) / 30)) * math.exp(-in_beat * 9)
        v = 0.0
        for n, s in enumerate((0, third, 7, 12)):
            f = root * 2 ** ((c + s) / 12)
            phase[n] = (phase[n] + f / RATE) % 1
            v += (phase[n] * 2 - 1) * 0.08
        fade = min(1, t / 0.5, (seconds - t) / 3)
        data += struct.pack("<h", int(max(-1, min(1, (v * (0.6 + 0.4 * math.exp(-in_beat * 4)) + kick * 0.6) * fade)) * 30000))
    path = os.path.join(out, name + ".wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(bytes(data))
    if title_ext != "wav":
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", path, os.path.join(out, name + "." + title_ext)], check=True)
        os.remove(path)


song("Gece Treni", 120, 220.0, True, 48)
song("Sahil Yolu", 124, 261.6, False, 48)
song("Deneme Grubu - Yavaş Dalga", 84, 196.0, False, 48)
song("Uzun Yol", 128, 246.9, True, 48, "wav")
