#!/usr/bin/env python3
"""bdl-gateway build/apply tool (stdlib only).

  pipeline.py build   [--destinations elasticsearch,s3] [--overlay FILE] [--out FILE]
  pipeline.py check   (build + safety validation, no network)
  pipeline.py apply   [--rollout] [--dry-run]       bindplane apply of Configuration bdl-gateway + Gateway resource bdl-gateway, optional rollout
  pipeline.py live    reduce-on|reduce-off|drop-debug-on|drop-debug-off|sample=<0..1>|undo   (rebuild + apply + rollout)
  pipeline.py status  (bindplane get configuration / rollout status for bdl-gateway)

Rules: only the Configuration bdl-gateway is applied; destinations must already exist (bdl-dest-<type>,
created by the destination/storage tooling). Nothing is ever deleted. Output goes to .build/pipelines/ (mode 600).
Env: BINDPLANE_PROFILE (default "default"), BDL_DESTINATIONS, CUSTOMER, SCENARIO, SAMPLE_DROP_RATIO, OVERLAY.
"""
import argparse
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
from bdlpipe.core import CONFIG_NAME, DEFAULTS, build_config, load_overlay, validate  # noqa: E402

BUILD = os.path.join(ROOT, ".build", "pipelines")
GATEWAY_YAML = os.path.join(ROOT, "configurations", "fleet", "gateway", "bdl-gateway.gateway.yaml")
STATE = os.path.join(BUILD, "live.state.json")
PROFILE = os.environ.get("BINDPLANE_PROFILE", "default")


def load_state():
    try:
        with open(STATE) as f:
            return json.load(f)
    except Exception:
        return {}


def save_state(s):
    os.makedirs(BUILD, exist_ok=True)
    fd = os.open(STATE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(s, f)


def env_file_value(key):
    """Read one non-secret key from .env (make does not export it; live targets would otherwise fall back to elasticsearch only)."""
    try:
        for line in open(os.path.join(os.path.dirname(__file__), "..", "..", ".env")):
            if line.startswith(key + "="):
                return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return None


def opts_from(args):
    o = {}
    d = args.destinations or os.environ.get("BDL_DESTINATIONS") or env_file_value("BDL_DESTINATIONS")
    if d:
        o["destinations"] = [x for x in d.split(",") if x]
    if os.environ.get("SAMPLE_DROP_RATIO"):
        o["sample"] = os.environ["SAMPLE_DROP_RATIO"]
    o.update(load_state())
    return o


def write_build(resources, out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.chmod(out, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write("\n---\n".join(json.dumps(r, indent=1) for r in resources) + "\n")
    return out


def bp(*a, check=True):
    cmd = ["bindplane", *a, "--profile", PROFILE]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if check and r.returncode != 0:
        sys.exit(f"FAIL: {' '.join(cmd[:3])}: {(r.stderr or r.stdout).strip()[:500]}")
    return r


def do_build(args):
    overlay = load_overlay(args.overlay or os.environ.get("OVERLAY"))
    res = build_config(opts_from(args), overlay)
    bad = validate(res)
    if bad:
        sys.exit("FAIL validation:\n  " + "\n  ".join(bad))
    out = write_build(res, args.out or os.path.join(BUILD, f"{CONFIG_NAME}.yaml"))
    return res, out


def dests_of(res):
    return [d["name"] for r in res for d in r["spec"]["destinations"]]


def do_apply(args, rollout):
    res, out = do_build(args)
    print(f"built {out} (mode 600), destinations: {', '.join(dests_of(res))}")
    if getattr(args, "dry_run", False):
        print("dry-run: not applying")
        return
    for d in dests_of(res):  # destinations are owned elsewhere: must exist, never created/modified here
        r = bp("get", "destination", d, check=False)
        if r.returncode != 0:
            sys.exit(f"FAIL: destination {d} not found in Bindplane. Apply it first (destination/storage tooling).")
    r = bp("apply", "-f", out)
    print(r.stdout.strip())
    # The Bindplane Gateway resource (owned by fleet-management) assigns this config to the gateway collectors.
    # Idempotent; its name is fixed to bdl-gateway so nothing outside the lab can be touched.
    if os.path.exists(GATEWAY_YAML):
        print(bp("apply", "-f", GATEWAY_YAML).stdout.strip())
    if rollout:
        r = bp("rollout", "start", CONFIG_NAME)
        print(r.stdout.strip())
        print(bp("rollout", "status", CONFIG_NAME, check=False).stdout.strip())


def do_live(args):
    st = load_state()
    cmd = args.action
    if cmd == "undo":
        st = {}
    elif cmd in ("reduce-on", "reduce-off"):
        st["reduce"] = cmd.endswith("on")
    elif cmd in ("drop-debug-on", "drop-debug-off"):
        st["drop_debug"] = cmd.endswith("on")
    elif cmd.startswith("sample="):
        v = float(cmd.split("=", 1)[1])
        if not 0 <= v <= 1:
            sys.exit("sample must be 0..1")
        st["sample"] = f"{round(v * 20) / 20:.2f}"
    else:
        sys.exit(f"unknown live action {cmd}")
    save_state(st)
    print(f"live state: {st or 'defaults'}")
    do_apply(args, rollout=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for n in ("build", "check", "apply", "live", "status"):
        s = sub.add_parser(n)
        s.add_argument("--destinations")
        s.add_argument("--overlay")
        s.add_argument("--out")
        s.add_argument("--dry-run", action="store_true")
        s.add_argument("--rollout", action="store_true")
        if n == "live":
            s.add_argument("action")
    a = ap.parse_args()
    if a.cmd == "build":
        _, out = do_build(a)
        print(out)
    elif a.cmd == "check":
        res, out = do_build(a)
        print(f"OK {out}: {len(res[0]['spec']['sources'])} sources, destinations {dests_of(res)}")
    elif a.cmd == "apply":
        do_apply(a, a.rollout)
    elif a.cmd == "live":
        do_live(a)
    elif a.cmd == "status":
        print(bp("get", "gateway", "bdl-gateway", check=False).stdout.strip())
        print(bp("get", "configuration", CONFIG_NAME).stdout.strip())
        print(bp("rollout", "status", CONFIG_NAME, check=False).stdout.strip())


if __name__ == "__main__":
    main()
