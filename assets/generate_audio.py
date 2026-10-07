#!/usr/bin/env python3
"""Recreate Crater Crew's original, deterministic mono sound effects (no dependencies)."""
import math
from pathlib import Path
import random
import struct
import wave

RATE = 44100
DEST = Path(__file__).resolve().parent / "audio"


def write(name, duration, sampler):
    samples = []
    rng = random.Random(90210)
    for i in range(int(duration * RATE)):
        t = i / RATE
        fade = min(1.0, t / 0.004, (duration - t) / 0.018)
        value = max(-0.95, min(0.95, sampler(t, rng) * fade))
        samples.append(struct.pack("<h", int(value * 32767)))
    DEST.mkdir(parents=True, exist_ok=True)
    with wave.open(str(DEST / (name + ".wav")), "wb") as audio:
        audio.setnchannels(1)
        audio.setsampwidth(2)
        audio.setframerate(RATE)
        audio.writeframes(b"".join(samples))


def fire(t, rng):
    # A rounded launch thump followed by a tiny air burst.
    return (0.46 * math.sin(2 * math.pi * (200 * t - 210 * t * t))
            + 0.20 * rng.uniform(-1, 1)) * math.exp(-17 * t)


explosion_noise = 0.0


def explosion(t, rng):
    global explosion_noise
    explosion_noise = explosion_noise * 0.90 + rng.uniform(-1, 1) * 0.10
    return (0.50 * math.sin(2 * math.pi * (66 * t - 18 * t * t))
            + 1.50 * explosion_noise) * math.exp(-6.7 * t)


def note(t, frequency):
    return math.sin(2 * math.pi * frequency * t) + 0.16 * math.sin(4 * math.pi * frequency * t)


def turn(t, rng):
    return sum(0.14 * note(t - start, freq) * math.exp(-8 * (t - start))
               for start, freq in [(0, 523.25), (0.09, 783.99)] if t >= start)


def win(t, rng):
    return sum(0.13 * note(t - start, freq) * math.exp(-4.7 * (t - start))
               for start, freq in [(0, 523.25), (0.12, 659.25), (0.24, 783.99),
                                    (0.39, 1046.50), (0.39, 659.25)] if t >= start)


if __name__ == "__main__":
    write("fire", 0.32, fire)
    write("explosion", 0.75, explosion)
    write("click", 0.065, lambda t, rng: 0.12 * note(t, 730) * math.exp(-65 * t))
    write("turn", 0.42, turn)
    write("win", 1.15, win)
    print("Wrote five original effects to", DEST)
