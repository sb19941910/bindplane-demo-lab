#!/usr/bin/env python3
"""Measures real input/output volume of the bdl-gateway pipeline. stdlib only.

Input   : counters of the generators (events and payload bytes actually delivered to the gateway; http://gen-<src>:9100).
Output  : Elasticsearch documents (_count) and on-disk store size (_stats/store, primaries) for index pattern logs-bdl-*;
          optional gateway self-metrics (otelcol_* counters) if GATEWAY_METRICS_URL answers.
Usage   : measure.py run SECONDS           snapshot, wait, snapshot, print delta table (+ JSON on last line)
          measure.py snapshot FILE | report BEFORE AFTER
Env     : ES_URL (http://elasticsearch:9200), ELASTIC_PASSWORD, GEN_SOURCES (app,infra,security,network),
          GEN_URL_FMT (http://gen-{}:9100/), ES_INDEX (logs-bdl-*), GATEWAY_METRICS_URL (http://gateway:8888/metrics)
Reduction % is computed on LOGS only (Elasticsearch receives logs): 1 - docs_out / logs_in. The raw-bytes output figure is an
ESTIMATE (docs_out x average input bytes per log); the store-size delta is measured but compressed and includes index overhead.
"""
import base64
import json
import os
import re
import sys
import time
import urllib.request

ES = os.environ.get("ES_URL", "http://elasticsearch:9200")
PW = os.environ.get("ELASTIC_PASSWORD", "")
SRCS = os.environ.get("GEN_SOURCES", "app,infra,security,network").split(",")
GEN_FMT = os.environ.get("GEN_URL_FMT", "http://gen-{}:9100/")
INDEX = os.environ.get("ES_INDEX", "logs-bdl-*")
GW = os.environ.get("GATEWAY_METRICS_URL", "http://gateway:8888/metrics")


def get(url, auth=False, timeout=5):
    req = urllib.request.Request(url)
    if auth and PW:
        req.add_header("Authorization", "Basic " + base64.b64encode(f"elastic:{PW}".encode()).decode())
    return urllib.request.urlopen(req, timeout=timeout).read().decode()


def snapshot():
    snap = {"t": time.time(), "gen": {}, "es": {}, "gateway": {}}
    for s in SRCS:
        try:
            snap["gen"][s] = json.loads(get(GEN_FMT.format(s)))
        except Exception as e:
            snap["gen"][s] = {"error": str(e)}
    try:
        snap["es"]["docs"] = json.loads(get(f"{ES}/{INDEX}/_count", True))["count"]
        st = json.loads(get(f"{ES}/{INDEX}/_stats/store", True))
        snap["es"]["store_bytes"] = st["_all"]["primaries"]["store"]["size_in_bytes"]
    except Exception as e:
        snap["es"]["error"] = str(e)
    try:
        for line in get(GW).splitlines():
            m = re.match(r'^(otelcol_(?:receiver_accepted|exporter_sent|exporter_send_failed)_(?:log_records|metric_points|spans)\S*?)(\{.*\})?\s+([0-9.e+]+)$', line)
            if m:
                lbl = re.search(r'(?:exporter|receiver)="([^"]+)"', m.group(2) or "")
                k = m.group(1) + ("|" + lbl.group(1) if lbl else "")
                snap["gateway"][k] = snap["gateway"].get(k, 0) + float(m.group(3))
    except Exception:
        snap["gateway"] = {}
    return snap


def d(a, b):
    return b - a


def report(a, b):
    secs = max(b["t"] - a["t"], 1e-9)
    rows = []
    in_logs = in_lb = 0
    sig = {"logs": 0, "spans": 0, "metrics": 0}
    sigb = {"logs": 0, "spans": 0, "metrics": 0}
    for s in SRCS:
        ga, gb = a["gen"].get(s, {}), b["gen"].get(s, {})
        if "error" in ga or "error" in gb:
            rows.append((f"gen-{s}", "UNREACHABLE", "", "", ""))
            continue
        ev = d(ga["events"], gb["events"])
        by = d(ga["bytes"], gb["bytes"])
        for k in sig:
            sig[k] += d(ga[k], gb[k])
            sigb[k] += d(ga["bytes_" + k], gb["bytes_" + k])
        rows.append((f"gen-{s}", ev, by, f"{ev / secs:.1f}/s", gb.get("profile", "")))
    in_logs, in_lb = sig["logs"], sigb["logs"]
    print(f"window {secs:.0f}s")
    print(f"{'input':<14}{'events':>10}{'bytes':>12}{'rate':>10}  profile")
    for r in rows:
        print(f"{r[0]:<14}{r[1]!s:>10}{r[2]!s:>12}{r[3]!s:>10}  {r[4]}")
    print(f"input total   logs={sig['logs']} spans={sig['spans']} metric_points={sig['metrics']}  "
          f"bytes logs={sigb['logs']} spans={sigb['spans']} metrics={sigb['metrics']}")
    res = {"window_s": round(secs, 1), "in_logs": in_logs, "in_log_bytes": in_lb, "in_spans": sig["spans"], "in_metrics": sig["metrics"]}
    if "error" not in a["es"] and "error" not in b["es"]:
        docs = d(a["es"]["docs"], b["es"]["docs"])
        store = d(a["es"]["store_bytes"], b["es"]["store_bytes"])
        avg = in_lb / in_logs if in_logs else 0
        red = (1 - docs / in_logs) * 100 if in_logs else 0
        est = docs * avg
        red_b = (1 - est / in_lb) * 100 if in_lb else 0
        print(f"output (ES {INDEX})  docs={docs}  store_bytes_delta={store} (measured, compressed)  raw_bytes_est={est:.0f} (estimate)")
        print(f"REDUCTION logs: events {red:.1f}%  (in {in_logs} -> out {docs});  est. raw bytes {red_b:.1f}% (estimate)")
        res.update({"out_docs": docs, "out_store_bytes": store, "reduction_events_pct": round(red, 1),
                    "out_raw_bytes_est": round(est), "reduction_bytes_est_pct": round(red_b, 1)})
    else:
        print("ES unavailable:", a["es"].get("error") or b["es"].get("error"))
    if a["gateway"] and b["gateway"]:
        print("gateway self-metrics (delta):")
        for k in sorted(b["gateway"]):
            print(f"  {k:<70}{b['gateway'][k] - a['gateway'].get(k, 0):>12.0f}")
        res["gateway"] = {k: b["gateway"][k] - a["gateway"].get(k, 0) for k in b["gateway"]}
        acc = sum(v for k, v in res["gateway"].items() if k.startswith("otelcol_receiver_accepted_log_records"))
        sent = sum(v for k, v in res["gateway"].items() if k.startswith("otelcol_exporter_sent_log_records"))
        if acc:
            print(f"gateway view: accepted {acc:.0f} logs, sent {sent:.0f} (all exporters)")
            if "out_docs" in res:
                print(f"REDUCTION vs gateway-accepted logs (ES only): {(1 - res['out_docs'] / acc) * 100:.1f}%")
                res["reduction_vs_gateway_accepted_pct"] = round((1 - res["out_docs"] / acc) * 100, 1)
    else:
        print("gateway self-metrics: not available (GATEWAY_METRICS_URL unreachable)")
    print("JSON " + json.dumps(res))


def main():
    c = sys.argv[1] if len(sys.argv) > 1 else "run"
    if c == "run":
        secs = float(sys.argv[2]) if len(sys.argv) > 2 else 60
        a = snapshot()
        time.sleep(secs)
        report(a, snapshot())
    elif c == "snapshot":
        json.dump(snapshot(), open(sys.argv[2], "w"))
    elif c == "report":
        report(json.load(open(sys.argv[2])), json.load(open(sys.argv[3])))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
