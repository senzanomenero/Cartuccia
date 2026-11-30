#!/usr/bin/env python3
"""Effetti sonori della Pulizia, sintetizzati (nessun file di terzi). SOLO due suoni.
Resources/Sounds/bin-open.wav  — leggerissimo coperchio di un bidone che si apre (inizio della pulizia)
Resources/Sounds/trash-empty.wav — carta accartocciata che cade, come il Cestino che si svuota (fine della pulizia)
Uso: python3 Scripts/make_tool_sounds.py"""
import math, os, random, sys
sys.path.insert(0, os.path.dirname(__file__))
from make_sounds import save, reverb, SR

random.seed(7)

def bandnoise(n, lo, hi):
    """Rumore filtrato passa-banda (due filtri a un polo)."""
    yl = yh = 0.0
    al = 1 - math.exp(-2 * math.pi * hi / SR)
    ah = 1 - math.exp(-2 * math.pi * lo / SR)
    out = []
    for _ in range(n):
        x = random.uniform(-1, 1)
        yl += al * (x - yl)          # passa-basso a `hi`
        yh += ah * (yl - yh)         # togliendo il passa-basso a `lo` resta la banda
        out.append(yl - yh)
    return out

# 1. Coperchio: piccolo «clac» metallico smorzato + soffio corto d'aria, molto discreto.
n = int(0.45 * SR)
out = [0.0] * n
for f, a, d in ((1180, 0.5, 38), (1830, 0.35, 46), (2710, 0.22, 60), (420, 0.4, 22)):
    for i in range(n):
        t = i / SR
        out[i] += a * math.sin(2 * math.pi * f * t) * math.exp(-d * t) * min(1, t / 0.002)
air = bandnoise(n, 600, 3000)
for i in range(n):
    t = i / SR
    out[i] = out[i] * 0.8 + air[i] * 0.5 * math.exp(-t * 14) * min(1, t / 0.01)
save('bin-open', reverb(out, seconds=0.25, wet=0.12, predelay=0.006))

# 2. Cestino svuotato: tanti granelli di carta che scricchiolano (0,1–0,7 s) e un fruscio che scende.
n = int(1.0 * SR)
out = [0.0] * n
crackle = bandnoise(n, 1800, 7000)
for _ in range(140):
    start = int(random.uniform(0.02, 0.72) * SR)
    length = int(random.uniform(0.004, 0.022) * SR)
    amp = random.uniform(0.25, 1.0) * (1 - start / n) ** 0.6
    for k in range(length):
        i = start + k
        if i >= n: break
        w = math.sin(math.pi * k / length)
        out[i] += crackle[i] * amp * w
fall = bandnoise(n, 200, 1400)
for i in range(n):
    t = i / SR
    env = math.exp(-((t - 0.45) / 0.22) ** 2)      # fruscio morbido a metà
    out[i] += fall[i] * env * 0.55
save('trash-empty', reverb(out, seconds=0.35, wet=0.15, predelay=0.008))
print('ok')

# 3. Minigioco della Salute, suoni 8-bit (onde quadre, melodie originali).
def square(freqs, dur, duty=0.5, vol=0.6, decay=0.0):
    """`freqs`: funzione t → frequenza (glissando) oppure numero fisso."""
    n = int(dur * SR); out = []; ph = 0.0
    for i in range(n):
        t = i / SR
        f = freqs(t) if callable(freqs) else freqs
        ph = (ph + f / SR) % 1.0
        env = min(1, t / 0.004) * (math.exp(-decay * t) if decay else 1) * min(1, (dur - t) / 0.01)
        out.append((1 if ph < duty else -1) * vol * env)
    return out

# salto: glissando che sale
save('jump', square(lambda t: 280 + 900 * (t / 0.13), 0.13, duty=0.5, vol=0.5, decay=6))
# punto: due note brevi in terza maggiore (Do6 → Mi6)
save('coin', square(1046.5, 0.05, duty=0.25, vol=0.5) + square(1318.5, 0.18, duty=0.25, vol=0.5, decay=12))
# game over: arpeggio che scende (Sol5 Mib5 Do5 Sol4) e nota lunga con vibrato
go = []
for f, d in ((783.99, 0.14), (622.25, 0.14), (523.25, 0.14), (392.0, 0.18)):
    go += square(f, d, duty=0.5, vol=0.45) + [0.0] * int(0.02 * SR)
go += square(lambda t: 261.63 * (1 + 0.015 * math.sin(2 * math.pi * 6 * t)), 0.55, duty=0.5, vol=0.45, decay=2.5)
save('gameover', go)
print('ok 8-bit')

# 4. Fine del controllo della Salute: due battiti morbidi («tu-tum») e un rintocco caldo in terza maggiore
#    che sale (Mi5 → Sol#5), coerente con il cuore del logo; niente 8-bit (quello è solo del minigioco).
def thump(f0, dur, vol):
    n = int(dur * SR); out = []; ph = 0.0
    for i in range(n):
        t = i / SR
        f = f0 * (1 + 0.6 * math.exp(-t * 40))           # piccola caduta di intonazione, come un battito
        ph += f / SR
        out.append(math.sin(2 * math.pi * ph) * vol * math.exp(-t * 22) * min(1, t / 0.003))
    return out
def bell(f, dur, vol, delay=0.0):
    n = int(delay * SR) + int(dur * SR); out = [0.0] * n
    for i in range(int(dur * SR)):
        t = i / SR
        env = vol * min(1, t / 0.006) * math.exp(-t * 4.2)
        s = sum(a * math.sin(2 * math.pi * f * m * t) for m, a in ((1, 1.0), (2, 0.28), (3, 0.08)))
        out[int(delay * SR) + i] = s * env
    return out
n = int(1.3 * SR)
hd = [0.0] * n
for off, v in ((0.0, 0.55), (0.17, 0.42)):
    for i, x in enumerate(thump(70, 0.25, v)):
        j = int(off * SR) + i
        if j < n: hd[j] += x
for f, d, v in ((659.25, 0.40, 0.22), (830.61, 0.52, 0.2)):
    for i, x in enumerate(bell(f, 0.75, v, delay=d)):
        if i < n: hd[i] += x
save('health-done', reverb(hd, seconds=0.4, wet=0.14, predelay=0.01))
print('ok salute')

# 5. Suoni della Pulizia RIPRISTINATI (erano stati tolti per errore; solo nell'app, mai nella barra dei menu).
#    Un «pop» per passo del controllo (pentatonica di Do che sale), accordo a fine controllo, fruscio a ogni eliminazione.
def tone(freq, dur, attack=0.004, decay=9.0, harm=(1, 0.35, 0.12), glide=0.0):
    n = int(dur * SR); out = []
    for i in range(n):
        t = i / SR
        f = freq * (1 + glide * min(1, t / 0.03))
        env = min(1, t / attack) * math.exp(-decay * t)
        out.append(env * sum(a * math.sin(2 * math.pi * f * (k + 1) * t) for k, a in enumerate(harm)))
    return out

for i, f in enumerate([261.63, 293.66, 329.63, 392.00, 440.00, 523.25, 587.33, 659.25]):
    save(f'step-{i}', reverb(tone(f, 0.2, decay=20, glide=0.03, harm=(1, 0.5, 0.18)), seconds=0.4, wet=0.2, predelay=0.012))
a = tone(659.25, 1.0, decay=4.0, harm=(1, 0.35, 0.1))
b = [0.0] * int(0.07 * SR) + tone(987.77, 0.95, decay=4.0, harm=(1, 0.3, 0.08))
mix = [x + (b[i] if i < len(b) else 0) * 0.8 for i, x in enumerate(a + [0.0] * max(0, len(b) - len(a)))]
save('scan-done', reverb(mix, seconds=0.9, wet=0.3))
random.seed(11)
n = int(0.32 * SR)
y, swish = 0.0, []
for i in range(n):
    x = random.uniform(-1, 1); t = i / SR
    fc = 2600 * math.exp(-t * 9) + 250
    y += (1 - math.exp(-2 * math.pi * fc / SR)) * (x - y)
    swish.append(y * min(1, t / 0.01) * math.exp(-t * 11))
thud = tone(110, 0.32, attack=0.003, decay=16, harm=(1, 0.3))
save('delete', reverb([swish[i] * 0.9 + thud[i] * 0.6 for i in range(n)], seconds=0.3, wet=0.12, predelay=0.01))

# 6. Smistamento: cartuccia che entra nello slot, sintetizzata da zero (solo toni e rumore generati qui): un piccolo «tic» acuto (~5 kHz, si spegne in ~4 ms), 255 ms dopo lo scatto forte
#    (4,8–5,6 kHz, ~7 ms), a +22 ms un rimbalzo più grave (~2,8 kHz, ~16 ms) e a +47 ms un ultimo tic leggero (~3 kHz).
random.seed(41)
n = int(0.36 * SR)
cart = [0.0] * n
def tick(at, vol, freqs, decay_ms, noise_band, noise_amt=0.6):
    burst = bandnoise(int(0.02 * SR), *noise_band)
    k = math.log(10) / (decay_ms / 1000)          # cala al 10% in `decay_ms`
    for i in range(int(0.06 * SR)):
        t = i / SR; j = int(at * SR) + i
        if j >= n: break
        env = math.exp(-t * k) * min(1, t / 0.0003)
        tone = sum(amp * math.sin(2 * math.pi * f * t + amp) for f, amp in freqs)
        x = burst[i] if i < len(burst) else 0.0
        cart[j] += vol * env * (tone * (1 - noise_amt) + x * noise_amt * 3)
tick(0.000, 0.28, ((5200, 1.0), (4600, 0.6)), 4, (3500, 8000))                  # tic iniziale
tick(0.255, 1.00, ((5600, 1.0), (4800, 0.8), (5200, 0.5)), 7, (3500, 8000))     # scatto forte
tick(0.277, 0.16, ((2800, 1.0), (3000, 0.6), (2000, 0.3)), 16, (1800, 4200), 0.4)   # rimbalzo
tick(0.302, 0.13, ((3000, 1.0), (2600, 0.5)), 6, (2000, 5000))                  # ultimo tic
save('sort-click', reverb(cart, seconds=0.1, wet=0.04, predelay=0.002))
print('ok ripristinati + clic')

# 7. Conferma morbida (es. «Usa quello del Mac» riuscito): due note vicine, Sol5 → Do6, campanella breve.
c1 = tone(783.99, 0.35, attack=0.005, decay=10, harm=(1, 0.25))
c2 = [0.0] * int(0.09 * SR) + tone(1046.5, 0.5, attack=0.005, decay=8, harm=(1, 0.2))
save('confirm', reverb([(c1[i] if i < len(c1) else 0) * 0.8 + c2[i] * 0.7 for i in range(len(c2))], seconds=0.4, wet=0.18))

# 8. Thor collegato / scollegato: due toni brevi e morbidi, su (Mi5 → La5) e giù (La5 → Mi5).
def two(f1, f2):
    x = tone(f1, 0.18, decay=14, harm=(1, 0.3)); y = [0.0] * int(0.08 * SR) + tone(f2, 0.3, decay=11, harm=(1, 0.3))
    return [(x[i] if i < len(x) else 0) * 0.7 + y[i] * 0.7 for i in range(len(y))]
save('thor-on', reverb(two(659.25, 880.0), seconds=0.3, wet=0.15))
save('thor-off', reverb(two(880.0, 659.25), seconds=0.3, wet=0.15))
print('ok conferma + Thor')
