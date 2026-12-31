"""Draws assets/request.wav and assets/done.wav, the app's two chimes."""
import math, struct, wave
RATE = 44100

def chime(path, notes):
    length = max(at for _, at in notes) + 0.55
    data = [0.0] * int(RATE * length)
    for hz, at in notes:
        for i in range(int(RATE * 0.55)):
            t = i / RATE
            level = min(1, t / 0.006) * math.exp(-t * 9) * min(1, (0.55 - t) / 0.03)
            tone = math.sin(2 * math.pi * hz * t) + 0.25 * math.sin(4 * math.pi * hz * t)
            if int(at * RATE) + i < len(data):
                data[int(at * RATE) + i] += 0.22 * level * tone
    with wave.open(path, "wb") as w:
        w.setnchannels(1), w.setsampwidth(2), w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in data))

chime("assets/request.wav", [(659.3, 0), (880.0, 0.14)])
chime("assets/done.wav", [(523.3, 0), (659.3, 0.1), (784.0, 0.2)])
