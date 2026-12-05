"""Finds the moments in a footage recording. Usage:
  python3 scan.py demo.mp4 [crop=0.5]          -> prints each change of on-screen text: "<seconds> <text>"
  python3 scan.py demo.mp4 frame 279 out.png   -> saves the full-size frame at 279s (to look at with Read)
  python3 scan.py demo.mp4 strip 612 640 out.png -> one frame a second from 612s to 640s, side by side
  python3 scan.py reel.mp4 sheet out.png       -> contact sheet of a finished Reel (one frame a second)
Times are on the same timeline build.py uses (fps filter + trim; never seek with -ss on these recordings)."""
import sys, os, json, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rl import ocr_scan, ff

src = sys.argv[1]
if len(sys.argv) > 2 and sys.argv[2] == "frame":
    t, out = float(sys.argv[3]), sys.argv[4]
    ff("-i", src, "-vf", f"fps=30,trim=start={t},setpts=PTS-STARTPTS,scale=600:-1", "-frames:v", "1", out)
elif len(sys.argv) > 2 and sys.argv[2] == "strip":
    a, b, out = float(sys.argv[3]), float(sys.argv[4]), sys.argv[5]
    n = int(b - a)
    ff("-i", src, "-vf", f"fps=30,trim=start={a}:end={b},setpts=PTS-STARTPTS,fps=1,crop=iw:ih*0.6:0:0,scale=220:-1,tile={min(n, 14)}x{(n + 13) // 14}", "-frames:v", "1", out)
elif len(sys.argv) > 2 and sys.argv[2] == "sheet":
    ff("-i", src, "-vf", "fps=1,scale=240:-1,tile=8x4", "-frames:v", "1", sys.argv[3])
else:
    crop = float(sys.argv[2]) if len(sys.argv) > 2 else 0.5
    r = ocr_scan(src, fps=2, crop=crop)
    json.dump(r, open(src + ".ocr.json", "w"))
    prev = ""
    for t, x in r:
        k = x[18:130]
        if k != prev: print(f"{t:7.1f} {k}")
        prev = k
