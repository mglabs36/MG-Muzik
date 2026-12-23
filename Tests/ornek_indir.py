"""Ayırma testi için MUSDB18'in 7 saniyelik örneklerinden birkaçını /tmp/ayirma içine yazar (yalnızca GitHub'da, depoya konmaz)."""
import os, subprocess
import musdb, numpy as np, soundfile as sf

os.makedirs("/tmp/ayirma", exist_ok=True)
db = musdb.DB(download=True, root="/tmp/musdb", subsets="test")
n = 0
for track in db:
    voice = track.targets["vocals"].audio
    if np.sqrt((voice ** 2).mean()) < 0.02:
        continue
    for name, data in (("karisim", track.audio), ("vokal", voice)):
        path = f"/tmp/ayirma/{n}-{name}.wav"
        # Biri 48 kHz'e çevrilir: hız dönüşümü de sınanır.
        out = path if n != 1 else "/tmp/gecici.wav"
        sf.write(out, data, track.rate, subtype="FLOAT")
        if n == 1:
            subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", out, "-ar", "48000", "-c:a", "pcm_f32le", path], check=True)
    n += 1
    if n == 6:
        break
print("örnek", n)
