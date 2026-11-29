import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
data = json.loads((ROOT / "timings.json").read_text(encoding="utf-8"))

inputs = []
for line in data["lines"]:
    inputs.extend(["-i", str(ROOT / "assets" / "audio" / "voice" / f"{line['id']}.mp3")])

filters = []
for index, line in enumerate(data["lines"]):
    delay = int(line["start"] * 1000)
    filters.append(f"[{index}:a]adelay={delay}|{delay}[a{index}]")

mix_inputs = "".join(f"[a{i}]" for i in range(len(data["lines"])))
filters.append(f"{mix_inputs}amix=inputs={len(data['lines'])}:duration=longest:normalize=0,apad=pad_dur=3[aout]")

output = ROOT / "assets" / "audio" / "voice.mp3"
command = ["ffmpeg", "-y", *inputs, "-filter_complex", ";".join(filters), "-map", "[aout]", "-c:a", "libmp3lame", "-b:a", "192k", str(output)]
subprocess.run(command, check=True, capture_output=True, text=True)
print(output)
