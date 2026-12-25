#!/usr/bin/env python3
"""Makes the sounds of the yule log from scratch: ticks, pops, snaps, a log landing and a log breaking.
No recording is used. Writes one mono WAV and the list of where each sound starts.
  python crackle.py OUT.wav OUT.json"""
import sys, json, wave
import numpy as np
SR = 44100; r = np.random.default_rng(1225)
def burst(n, decay, bright):
    """Noise that starts at once and dies away; bright 0...1."""
    x = r.normal(size=n) * np.exp(-np.arange(n) / (decay * SR)); f = np.fft.rfft(x); hz = np.fft.rfftfreq(n, 1 / SR)
    lo, hi = 500 + 900 * bright, 3500 + 11000 * bright
    return np.fft.irfft(f * (1 / (1 + (lo / np.maximum(hz, 1)) ** 4)) / (1 + (hz / hi) ** 4), n)
def ring(n, hz, decay, a=1.0, bend=0.0):
    t = np.arange(n) / SR; return a * np.sin(2 * np.pi * (hz * t + bend * t * t) + r.uniform(0, 6.28)) * np.exp(-t / decay)
def put(out, at, x, g=1.0):
    at = int(at); e = max(at, min(len(out), at + len(x))); out[at:e] += g * x[:e - at]
def snap(size):
    """One crack in the wood: dry wood fibre giving way. All edge and no body, however big: a bigger one is louder and
    splinters more, but it never gets deep. size 0...1."""
    n = int(SR * (0.04 + 0.12 * size)); out = np.zeros(n)
    # The crack itself starts within a sample and is over in a millisecond or two.
    put(out, 0, burst(int(SR * 0.012), 0.00035 + 0.0011 * size, 1.0 - 0.15 * size), 1.0)
    click = np.zeros(16); click[:4] = [1, -0.95, 0.5, -0.2]; put(out, 0, click, 2.6)
    for _ in range(3 + int(4 * size)):      # the splinter rings, thin and high, very briefly
        hz = np.exp(r.uniform(np.log(1900 - 600 * size), np.log(7500 - 2500 * size))); put(out, r.integers(0, 30), ring(n, hz, r.uniform(0.0006, 0.0018 + 0.0018 * size)), r.uniform(0.12, 0.45))
    # The two halves of a snap: a second edge right behind the first.
    if size > 0.2: put(out, int(SR * r.uniform(0.0015, 0.0045)), burst(int(SR * 0.008), 0.0005 + 0.0007 * size, 1.0), 0.75)
    # A crack seldom comes alone: smaller ones run along behind it.
    at = 0
    for _ in range(r.poisson(0.7 + 4.0 * size)):
        at += int(SR * r.exponential(0.007 + 0.012 * size)); m = int(SR * 0.01)
        if at + m < n: put(out, at, burst(m, r.uniform(0.0002, 0.0007), r.uniform(0.8, 1)), r.uniform(0.10, 0.50) * np.exp(-at / (0.05 * SR)))
    f = np.fft.rfft(out); hz = np.fft.rfftfreq(n, 1 / SR)
    return np.fft.irfft(f / (1 + (900 / np.maximum(hz, 1)) ** 6) / (1 + (hz / (7000 - 3800 * size)) ** 2), n)
def room(x, wet, low=160):
    """The brick box around it: a few quick echoes and a short, dull tail."""
    n = len(x) + int(SR * 0.28); y = np.zeros(n); y[:len(x)] += x
    for ms, g in ((1.9, 0.34), (3.1, -0.26), (4.4, 0.24), (6.7, 0.17), (9.8, -0.12)): put(y, int(ms / 1000 * SR), x, g * wet)
    t = np.arange(int(SR * 0.26)) / SR; tail = r.normal(size=len(t)) * np.exp(-t / 0.040); f = np.fft.rfft(tail); hz = np.fft.rfftfreq(len(t), 1 / SR)
    tail = np.fft.irfft(f / (1 + (hz / 5200) ** 2) * (1 / (1 + (low / np.maximum(hz, 1)) ** 4)), len(t)); tail /= np.sqrt((tail ** 2).sum())
    w = np.fft.irfft(np.fft.rfft(x, 2 * n) * np.fft.rfft(tail, 2 * n), 2 * n)[:n]; return y + w * wet * 0.30
def thud():
    n = int(SR * 0.55); out = np.zeros(n)
    for hz, d, g in ((62, 0.075, 1.6), (104, 0.055, 1.1), (171, 0.035, 0.8), (288, 0.022, 0.5), (430, 0.014, 0.35)): put(out, 0, ring(n, hz * r.uniform(0.94, 1.06), d, g, bend=-60))
    k = burst(int(SR * 0.10), 0.012, 0.15); put(out, 0, k / np.abs(k).max(), 1.1)
    at = int(SR * r.uniform(0.07, 0.11)); put(out, at, ring(n, 88, 0.045, 0.7)); put(out, at, burst(int(SR * 0.05), 0.008, 0.2), 0.8)     # it bounces once
    for _ in range(16): put(out, int(SR * r.uniform(0.01, 0.42) ** 1.2), snap(r.uniform(0.02, 0.30)), r.uniform(0.08, 0.35))
    return out
def crumble():
    n = int(SR * 0.95); out = np.zeros(n); put(out, 0, snap(1.0), 1.5); put(out, int(SR * 0.03), snap(0.8), 1.0)
    put(out, int(SR * 0.17), ring(n, 150, 0.03, 0.35)); put(out, int(SR * 0.17), burst(int(SR * 0.12), 0.03, 0.1), 0.9)
    for _ in range(46): put(out, int(SR * min(0.05 + r.exponential(0.20), 0.80)), snap(r.uniform(0.0, 0.35)), r.uniform(0.05, 0.40)) 
    return out
kinds = [("tick", [snap(s) for s in np.linspace(0.0, 0.16, 12)], 0.45, 0.6, 900), ("pop", [snap(s) for s in np.linspace(0.22, 0.55, 10)], 0.72, 0.7, 900), ("snap", [snap(s) for s in np.linspace(0.62, 1.0, 7)], 0.95, 0.8, 900),
         ("land", [thud() for _ in range(3)], 0.98, 0.9, 160), ("break", [crumble() for _ in range(2)], 0.95, 1.0, 160)]
out, index = [], {}; at = 0
for name, xs, peak, wet, low in kinds:
    index[name] = []
    for x in xs:
        y = room(x, wet, low); y *= peak / np.abs(y).max(); big = np.nonzero(np.abs(y) > 0.0012)[0][-1] + 1; y = y[:big]; f = min(400, big); y[-f:] *= np.linspace(1, 0, f)
        index[name].append([at, len(y)]); out.append(y); at += len(y)
a = np.concatenate(out)
with wave.open(sys.argv[1], "wb") as w: w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((np.clip(a, -1, 1) * 32767).astype("<i2").tobytes())
json.dump(index, open(sys.argv[2], "w")); print(round(at / SR, 1), "s", {k: len(v) for k, v in index.items()})
