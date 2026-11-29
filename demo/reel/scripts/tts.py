import asyncio
import json
import subprocess
from pathlib import Path

import edge_tts

ROOT = Path(__file__).resolve().parent.parent
VOICE_DIR = ROOT / "assets" / "audio" / "voice"
VOICE_DIR.mkdir(parents=True, exist_ok=True)

VOICE = "en-US-AvaMultilingualNeural"
RATE = "-4%"

LINES = [
    "Every subscription app loses people at the cancel button. What if that button offered a pause instead?",
    "Our hypothesis: a thirty day pause saves more subscriptions than a downgrade, without flooding support.",
    "One Flagsmith multivariate flag. Three keyed variants: control, pause thirty days, and downgrade.",
    "Fifteen thousand simulated members. Flagsmith assigns every identity, and both events use that same identifier.",
    "The primary metric is subscription retained thirty day. The guardrail is support contact.",
    "Pause wins. Thirteen point one percent retained versus ten point one for control. A twenty nine percent lift, over ninety nine percent chance of being best.",
    "But support contacts climbed thirty four percent. So we don't ship globally. We ship pause to the low support segment only. One flag, one experiment, one reversible decision.",
]


async def generate():
    timings = []
    cursor = 0.0
    for index, text in enumerate(LINES, start=1):
        path = VOICE_DIR / f"line-{index:02d}.mp3"
        await edge_tts.Communicate(text, VOICE, rate=RATE).save(str(path))
        probe = subprocess.run(
            [
                "ffprobe", "-v", "error", "-show_entries", "format=duration",
                "-of", "default=nw=1:nk=1", str(path),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        duration = float(probe.stdout.strip())
        timings.append(
            {"id": f"line-{index:02d}", "text": text, "start": round(cursor, 3), "duration": round(duration, 3)}
        )
        cursor += duration + 0.45

    (ROOT / "timings.json").write_text(json.dumps({"voice": VOICE, "total": round(cursor, 3), "lines": timings}, indent=2), encoding="utf-8")
    print(json.dumps({"total": round(cursor, 3), "lines": len(timings)}, indent=2))


asyncio.run(generate())
