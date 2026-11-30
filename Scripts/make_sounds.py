#!/usr/bin/env python3
"""Effetti sonori dell'avvio, sintetizzati (nessun file di terzi): Resources/Sounds/{whoosh,insert}.wav
Uso: python3 Scripts/make_sounds.py"""
import math, random, struct, wave, os
SR = 44100
random.seed(7)

def save(name, samples):
    os.makedirs('Resources/Sounds', exist_ok=True)
    peak = max(1e-9, max(abs(x) for x in samples))
    with wave.open(f'Resources/Sounds/{name}.wav', 'w') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(b''.join(struct.pack('<h', int(max(-1, min(1, x / peak * 0.9)) * 32767)) for x in samples))

def lowpass(xs, cutoff_fn):
    y, out = 0.0, []
    for i, x in enumerate(xs):
        fc = cutoff_fn(i / SR)
        a = 1 - math.exp(-2 * math.pi * fc / SR)
        y += a * (x - y); out.append(y)
    return out

def reverb(dry, seconds=1.1, wet=0.45, predelay=0.025):
    """Riverbero semplice (Schroeder: 4 comb in parallelo + 2 allpass) con coda di `seconds`."""
    n = len(dry) + int(seconds * SR)
    x = dry + [0.0] * (n - len(dry))
    pre = int(predelay * SR)
    xd = [0.0] * pre + x[:n - pre]
    out = [0.0] * n
    for d, g in ((1557, 0.84), (1617, 0.83), (1491, 0.85), (1422, 0.86)):
        buf = [0.0] * n
        for i in range(n):
            buf[i] = xd[i] + (g * buf[i - d] if i >= d else 0)
            out[i] += buf[i] * 0.25
    for d, g in ((225, 0.5), (556, 0.5)):
        y = [0.0] * n
        for i in range(n):
            xi = out[i]; xdd = out[i - d] if i >= d else 0; yd = y[i - d] if i >= d else 0
            y[i] = -g * xi + xdd + g * yd
        out = y
    return [x[i] * (1 - wet) + out[i] * wet for i in range(n)]

# Fruscio breve e morbido per la rotazione (rumore filtrato che sale e scende).
n = int(0.32 * SR)
noise = [random.uniform(-1, 1) for _ in range(n)]
sw = lowpass(noise, lambda t: 500 + 2600 * math.sin(math.pi * min(t / 0.32, 1)))
sw = [x * math.sin(math.pi * i / n) ** 2 * 0.6 for i, x in enumerate(sw)]
sw = reverb(sw, seconds=0.4, wet=0.1)                  # stesso ambiente dell'innesto
save('whoosh', sw)

# Inserimento: «clac» meccanico corto + colpo basso, un po' lontano (alti attenuati) e riverberato.
n = int(0.45 * SR)
out = []
for i in range(n):
    t = i / SR
    f = 95 * math.exp(-t * 6) + 48                       # tonfo che scende di tono
    thump = math.sin(2 * math.pi * f * t) * math.exp(-t * 11)
    click = random.uniform(-1, 1) * math.exp(-t * 900) * 0.7
    tick = math.sin(2 * math.pi * 2300 * t) * math.exp(-t * 70) * 0.12
    snap = math.sin(2 * math.pi * 640 * t) * math.exp(-t * 45) * 0.25
    out.append(thump * 0.9 + click + tick + snap)
out = lowpass(out, lambda t: 7500)                       # quasi come l'originale
out = reverb(out, seconds=0.45, wet=0.14)
fade = int(0.2 * SR)                                     # coda che si spegne pulita
for i in range(fade):
    out[-fade + i] *= 1 - i / fade
save('insert', out)
print('ok')
