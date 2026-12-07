"""Secret scan of working tree and full git history. Prints ONLY counts and file paths / short commit ids, never matched text.
Exact-value check: values of secret-looking keys from .env (read here, never printed) are searched everywhere.
usage: python3 -I secret_scan.py <repo_root>"""
import os, re, subprocess, sys
root = sys.argv[1]; os.chdir(root)
SECRET_KEYS = re.compile(r"(PASSWORD|SECRET|TOKEN|API_KEY|ACCESS_KEY|ENCRYPTION_KEY)", re.I)
vals = {}
if os.path.exists(".env"):
    for l in open(".env", errors="ignore"):
        l = l.rstrip("\n")
        if "=" in l and not l.lstrip().startswith("#"):
            k, v = l.split("=", 1)
            if SECRET_KEYS.search(k) and len(v.strip()) >= 8: vals[k] = v.strip().strip('"').strip("'")
print(f"exact-value candidates loaded from .env: {len(vals)} (values not shown)")
PATTERNS = {
 "private-key": re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
 "aws-access-key": re.compile(r"AKIA[0-9A-Z]{16}"),
 "github-token": re.compile(r"gh[pousr]_[A-Za-z0-9]{36,}"),
 "dynatrace-token": re.compile(r"dt0[cs]0[0-9]\.[A-Za-z0-9]{8,}\.[A-Za-z0-9]{20,}"),
 "slack-token": re.compile(r"xox[baprs]-[A-Za-z0-9-]{10,}"),
 "bearer-token": re.compile(r"[Bb]earer [A-Za-z0-9._~+/=-]{24,}"),
 "long-hex": re.compile(r"(?<![A-Za-z0-9/])[a-f0-9]{40,}(?![A-Za-z0-9])"),
 "uuid-secret-assign": re.compile(r"(SECRET_KEY|API_KEY|OPAMP_SECRET)[\"']?\s*[:=]\s*[\"']?[A-Za-z0-9-]{20,}"),
}
BENIGN = re.compile(r"\$\{|\$[A-Z_]+|env:|<[a-z_ -]+>|sha256:|config-hash|example|placeholder", re.I)
def scan_line(line):
    hits = []
    for k, v in vals.items():
        if v in line: hits.append("VALUE:" + k)
    for n, p in PATTERNS.items():
        m = p.search(line)
        if m and not BENIGN.search(line): hits.append(n)
    return hits
SKIP_DIRS = {".git", ".build", "__pycache__", ".venv"}
tree = {}
for dp, dn, fn in os.walk("."):
    dn[:] = [d for d in dn if d not in SKIP_DIRS]
    for f in fn:
        p = os.path.join(dp, f)[2:]
        if f == ".env" or p.endswith((".pyc", ".gz", ".png", ".tsv")): continue
        try: data = open(p, "r", errors="ignore").read().splitlines()
        except Exception: continue
        for i, line in enumerate(data, 1):
            for h in scan_line(line): tree.setdefault((p, h), []).append(i)
print(f"WORKTREE findings: {len(tree)}")
for (p, h), ls in sorted(tree.items()): print(f"  WORKTREE {h} {p}:{','.join(map(str, ls[:5]))}")
# .build: exact secrets may exist (rendered configs) but must be mode 600/700 and ignored
bl = []
if os.path.isdir(".build"):
    for dp, dn, fn in os.walk(".build"):
        for f in fn:
            p = os.path.join(dp, f)
            try: txt = open(p, errors="ignore").read()
            except Exception: continue
            if any(v in txt for v in vals.values()) and (os.stat(p).st_mode & 0o077): bl.append(p)
print(f".build files containing secrets with group/world access: {len(bl)}")
for p in bl: print("  BUILD-PERM", p)
# git history: all refs, every added/removed line
hist = {}
proc = subprocess.Popen(["git", "log", "-p", "--all", "--no-color", "--format=COMMIT %h"], stdout=subprocess.PIPE, text=True, errors="ignore")
commit = fname = ""
n_lines = 0
for line in proc.stdout:
    if line.startswith("COMMIT "): commit = line.split()[1]; continue
    if line.startswith("diff --git"): fname = line.split(" b/")[-1].strip(); continue
    if not line or line[0] not in "+-" or line.startswith(("+++", "---")): continue
    n_lines += 1
    for h in scan_line(line): hist.setdefault((commit, fname, h), 0); hist[(commit, fname, h)] += 1
commits = subprocess.run(["git", "rev-list", "--all", "--count"], capture_output=True, text=True).stdout.strip()
print(f"HISTORY: {commits} commit(s), {n_lines} added/removed lines scanned, findings: {len(hist)}")
for (c, f, h), n in sorted(hist.items()): print(f"  HISTORY {h} {c} {f} x{n}")
tracked_env = subprocess.run(["git", "log", "--all", "--oneline", "--", ".env"], capture_output=True, text=True).stdout.strip()
print("HISTORY .env ever committed:", "YES" if tracked_env else "no")
sys.exit(1 if (tree or hist or bl or tracked_env) else 0)
