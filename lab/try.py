import base64, os, pathlib, re, subprocess, sys, tempfile, time
src = pathlib.Path("scripts/shots/app.py").read_text().replace("\nmain()\n", "\n")
sys.argv[0] = "scripts/shots/app.py"
g = {"__file__": os.path.abspath("scripts/shots/app.py"), "__name__": "x"}
exec(src, g)
tools = pathlib.Path(tempfile.mkdtemp())
for n, f in [("pointer", "scripts/shots/pointer.swift"), ("hand", "lab/hand.swift")]:
    g["run"]("swiftc", "-o", tools / n, f)
work = pathlib.Path(tempfile.mkdtemp())
s = g["Screen"](pathlib.Path("build/BudgetBridge.app").resolve(), tools / "pointer", work)
def hand(*a, wait=1.2): g["run"](tools / "hand", *a); time.sleep(wait)
def shot(n):
    f = f"/tmp/{n}.jpg"
    g["run"]("screencapture", "-x", "-tjpg", f)
    print("IMG", n, base64.b64encode(open(f, "rb").read()).decode(), flush=True)
    print("FOLDERS", n, sorted(p.name for p in work.glob("研究費/*/科研費A*/20_*/*")), flush=True)
s.arrange()
try:
    exec(pathlib.Path("lab/steps.py").read_text())
finally:
    s.close()
