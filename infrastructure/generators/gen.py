#!/usr/bin/env python3
"""Generic, configurable telemetry generator (one image, SOURCE selects the source).

Sources : app (OTLP/HTTP logs+traces+metrics), infra (OTLP host/container logs+metrics),
          security (syslog: CEF firewall over UDP, RFC5424 auth/audit over TCP),
          network (RFC5424 network syslog over TCP + SNMP-poll style JSON over HTTP).
Profiles: normal, high, app-failure, infra-incident, security-incident, high-volume.
Env     : SOURCE, EPS (events/s, usually from EPS_<SOURCE>), SEED, PROFILE, GATEWAY_HOST,
          CONTROL_FILE (JSON, re-read every second, overrides env), STATS_PORT (default 9100).
Control file example: {"profile":"app-failure"} or {"faults":["bruteforce"],"multiplier":2}
All data is synthetic (documentation IP ranges, example.com addresses, fake card numbers).
No customer content: the 'customer' attribute is added by the pipeline, not here.
"""
import datetime as dt
import json
import os
import random
import socket
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer

SOURCE = os.environ["SOURCE"]
EPS = float(os.environ.get("EPS", "10"))
SEED = int(os.environ.get("SEED", "42"))
PROFILE = os.environ.get("PROFILE", "normal")
GATEWAY = os.environ.get("GATEWAY_HOST", "gateway")
CONTROL = os.environ.get("CONTROL_FILE", "/control/faults.json")
STATS_PORT = int(os.environ.get("STATS_PORT", "9100"))
OTLP_HTTP = int(os.environ.get("GATEWAY_OTLP_HTTP_PORT", "4318"))
SYSLOG_UDP = int(os.environ.get("GATEWAY_SYSLOG_UDP_PORT", "5514"))
SYSLOG_TCP = int(os.environ.get("GATEWAY_SYSLOG_TCP_PORT", "5515"))
HTTP_SRC = int(os.environ.get("GATEWAY_HTTP_PORT", "8081"))

# profile -> (multiplier, faults)
PROFILES = {
    "normal": (1.0, []),
    "high": (3.0, []),
    "app-failure": (1.0, ["app_failure"]),
    "infra-incident": (1.0, ["infra_incident"]),
    "security-incident": (1.0, ["bruteforce", "portscan", "auditclear"]),
    "high-volume": (10.0, ["debug_flood"]),
}
rnd = random.Random(f"{SOURCE}-{SEED}")
STATS = {"source": SOURCE, "profile": PROFILE, "started": time.time(),
         "logs": 0, "spans": 0, "metrics": 0, "events": 0, "bytes": 0, "bytes_logs": 0, "bytes_spans": 0,
         "bytes_metrics": 0, "post_errors": 0}
LOCK = threading.Lock()


def count(signal, n, nbytes):
    with LOCK:
        STATS[signal] += n
        STATS["events"] += n
        STATS["bytes"] += nbytes
        STATS["bytes_" + signal] += nbytes


def now():
    return dt.datetime.now(dt.timezone.utc)


def control():
    """Returns (multiplier, set(faults), profile)."""
    prof = PROFILE
    mult, faults = PROFILES.get(prof, PROFILES["normal"])
    faults = set(faults)
    try:
        with open(CONTROL) as f:
            c = json.load(f)
        if c.get("profile") in PROFILES:
            prof = c["profile"]
            mult, fl = PROFILES[prof]
            faults = set(fl)
        faults |= set(c.get("faults", []))
        mult = float(c.get("multiplier", mult))
    except Exception:
        pass
    STATS["profile"] = prof
    return mult, faults, prof


def wpick(table):
    r = rnd.uniform(0, sum(w for w, _ in table))
    for w, v in table:
        r -= w
        if r <= 0:
            return v
    return table[-1][1]


def kv(k, v):
    if isinstance(v, bool):
        return {"key": k, "value": {"boolValue": v}}
    if isinstance(v, int):
        return {"key": k, "value": {"intValue": str(v)}}
    if isinstance(v, float):
        return {"key": k, "value": {"doubleValue": v}}
    return {"key": k, "value": {"stringValue": str(v)}}


def attrs(d):
    return [kv(k, v) for k, v in d.items()]


def int_ip():
    return f"10.{rnd.choice([10, 20, 30])}.{rnd.randint(1, 254)}.{rnd.randint(1, 254)}"


def ext_ip():
    return f"{rnd.choice([198, 203])}.{rnd.choice([51, 0])}.{rnd.choice([100, 113])}.{rnd.randint(1, 254)}"


def email():
    return f"{rnd.choice(['alex', 'sam', 'kim', 'robin', 'jo', 'max'])}.{rnd.choice(['doe', 'roe', 'poe', 'moe'])}{rnd.randint(1, 99)}@example.com"


def card():
    return "4111-1111-1111-" + f"{rnd.randint(0, 9999):04d}"


def hexid(n):
    return "%0*x" % (n, rnd.getrandbits(n * 4))


# ------------------------------------------------------------------ transports
class Out:
    def __init__(self):
        self.udp = None
        self.tcp = {}

    def post(self, port, path, obj, signal, n):
        body = json.dumps(obj).encode()
        req = urllib.request.Request(f"http://{GATEWAY}:{port}{path}", data=body,
                                     headers={"Content-Type": "application/json"})
        try:
            urllib.request.urlopen(req, timeout=5).read()
            count(signal, n, len(body))
        except Exception as e:
            STATS["post_errors"] += 1
            print(f"post failed {port}{path}: {e}", file=sys.stderr, flush=True)

    def udp_send(self, line):
        if not self.udp:
            self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        b = line.encode()
        try:
            self.udp.sendto(b, (GATEWAY, SYSLOG_UDP))
            count("logs", 1, len(b))
        except OSError:
            STATS["post_errors"] += 1

    def tcp_send(self, line):
        b = (line + "\n").encode()
        for _ in range(2):
            try:
                if not self.tcp.get(SYSLOG_TCP):
                    self.tcp[SYSLOG_TCP] = socket.create_connection((GATEWAY, SYSLOG_TCP), timeout=5)
                self.tcp[SYSLOG_TCP].sendall(b)
                count("logs", 1, len(b))
                return
            except OSError:
                self.tcp[SYSLOG_TCP] = None
                time.sleep(0.5)
        STATS["post_errors"] += 1


def rfc3164(pri, host, app, msg):
    t = now()
    return f"<{pri}>{t.strftime('%b')} {t.day:>2} {t.strftime('%H:%M:%S')} {host} {app}: {msg}"


def rfc5424(pri, host, app, msg, pid="-", mid="-"):
    return f"<{pri}>1 {now().isoformat(timespec='milliseconds').replace('+00:00', 'Z')} {host} {app} {pid} {mid} - {msg}"


def log_rec(sev, body, a):
    sevnum = {"DEBUG": 5, "INFO": 9, "WARN": 13, "ERROR": 17}[sev]
    ts = str(time.time_ns())
    return {"timeUnixNano": ts, "observedTimeUnixNano": ts, "severityText": sev, "severityNumber": sevnum,
            "body": {"stringValue": body}, "attributes": attrs(a)}


# ------------------------------------------------------------------ source: app
SERVICES = [("frontend", "GET", "/"), ("cart", "POST", "/cart/add"), ("checkout", "POST", "/checkout"),
            ("payment", "POST", "/charge"), ("shipping", "GET", "/quote"), ("recommendation", "GET", "/recs"),
            ("productcatalog", "GET", "/products")]
APP_COUNTERS = {s[0]: 0 for s in SERVICES}


def gen_app(out, faults, mult, tick):
    n = max(1, int(EPS * mult / 3))  # one request ~ 3 logs + 3-5 spans
    logs = {s[0]: [] for s in SERVICES}
    spans = []
    failing = "app_failure" in faults
    flood = "debug_flood" in faults
    for _ in range(n):
        tid = hexid(32)
        t0 = time.time_ns()
        chain = rnd.sample(SERVICES[1:], rnd.randint(2, 4))
        root_id = hexid(16)
        total = 0
        for svc, method, path in chain:
            err = rnd.random() < (0.35 if failing and svc in ("checkout", "payment") else 0.01)
            lat_ms = rnd.lognormvariate(3.2, 0.5) * (8 if failing and svc in ("checkout", "payment") else 1)
            sid = hexid(16)
            end = t0 + int(lat_ms * 1e6)
            spans.append((svc, {"traceId": tid, "spanId": sid, "parentSpanId": root_id, "name": f"{method} {path}",
                                "kind": 2, "startTimeUnixNano": str(t0), "endTimeUnixNano": str(end),
                                "attributes": attrs({"http.request.method": method, "http.route": path,
                                                     "http.response.status_code": 500 if err else 200}),
                                "status": {"code": 2 if err else 1}}))
            total += lat_ms
            APP_COUNTERS[svc] += 1
            r = rnd.random()
            if err:
                logs[svc].append(log_rec("ERROR", f"{method} {path} failed: upstream timeout after {int(lat_ms)}ms",
                                         {"trace_id": tid, "http.route": path, "error.type": "timeout"}))
            elif svc == "payment" and r < 0.5:
                logs[svc].append(log_rec("INFO", f"charge ok card {card()} receipt to {email()}",
                                         {"trace_id": tid, "payment.method": "card"}))
            elif r < 0.45:
                logs[svc].append(log_rec("INFO", f"{method} {path} 200 in {int(lat_ms)}ms",
                                         {"trace_id": tid, "http.route": path, "user.email": email()}))
            else:
                logs[svc].append(log_rec("DEBUG", f"cache refresh key={hexid(8)} entries={rnd.randint(10, 900)}",
                                         {"trace_id": tid}))
        spans.append(("frontend", {"traceId": tid, "spanId": root_id, "name": "GET /",
                                   "kind": 2, "startTimeUnixNano": str(t0), "endTimeUnixNano": str(t0 + int(total * 1e6)),
                                   "attributes": attrs({"http.request.method": "GET", "http.route": "/"}),
                                   "status": {"code": 1}}))
        logs["frontend"].append(log_rec("INFO", f"GET / 200 trace={tid}", {"trace_id": tid}))
        if rnd.random() < 0.3:  # health probe noise
            logs["frontend"].append(log_rec("INFO", "GET /healthz 200 OK", {"event.name": "health"}))
        extra = int(EPS * mult * 0.5) if flood else 0
        for _ in range(extra):
            logs["productcatalog"].append(log_rec("DEBUG", f"DEBUG verbose trace dump {hexid(24)}", {"event.name": "debug"}))
    for svc, recs in logs.items():
        if recs:
            out.post(OTLP_HTTP, "/v1/logs", {"resourceLogs": [{
                "resource": {"attributes": attrs({"service.name": svc, "service.namespace": "shop",
                                                  "deployment.environment": "demo", "host.name": f"app-node-{(len(svc) % 3) + 1}"})},
                "scopeLogs": [{"scope": {"name": "gen.app"}, "logRecords": recs}]}]}, "logs", len(recs))
    by = {}
    for svc, sp in spans:
        by.setdefault(svc, []).append(sp)
    for svc, sps in by.items():
        out.post(OTLP_HTTP, "/v1/traces", {"resourceSpans": [{
            "resource": {"attributes": attrs({"service.name": svc, "service.namespace": "shop"})},
            "scopeSpans": [{"scope": {"name": "gen.app"}, "spans": sps}]}]}, "spans", len(sps))
    if tick % 10 == 0:  # metrics every 10 s
        t = str(time.time_ns())
        ms = []
        for svc, c in APP_COUNTERS.items():
            ms.append((svc, {"name": "http.server.request.count", "unit": "{request}", "sum": {
                "aggregationTemporality": 2, "isMonotonic": True,
                "dataPoints": [{"timeUnixNano": t, "startTimeUnixNano": str(int(STATS["started"] * 1e9)), "asInt": str(c)}]}}))
            ms.append((svc, {"name": "http.server.duration.p95", "unit": "ms", "gauge": {"dataPoints": [{
                "timeUnixNano": t, "asDouble": round(rnd.lognormvariate(4, 0.3) * (6 if failing and svc in ("checkout", "payment") else 1), 2)}]}}))
        for svc in APP_COUNTERS:
            out.post(OTLP_HTTP, "/v1/metrics", {"resourceMetrics": [{
                "resource": {"attributes": attrs({"service.name": svc, "service.namespace": "shop"})},
                "scopeMetrics": [{"scope": {"name": "gen.app"}, "metrics": [m for s, m in ms if s == svc]}]}]}, "metrics", 2)


# ------------------------------------------------------------------ source: infra
HOSTS = [f"node-{i:02d}" for i in range(1, 7)]
CONTAINERS = ["nginx", "redis", "postgres", "api", "worker", "kafka"]


def gen_infra(out, faults, mult, tick):
    n = max(1, int(EPS * mult))
    inc = "infra_incident" in faults
    flood = "debug_flood" in faults
    recs = []
    for _ in range(n):
        host, ctr = rnd.choice(HOSTS), rnd.choice(CONTAINERS)
        k = wpick([(40, "stdout"), (20, "debug"), (15, "health"), (10, "kubelet"), (15, "kernel")])
        if inc and host in ("node-02", "node-03") and rnd.random() < 0.4:
            k = rnd.choice(["oom", "disk", "throttle"])
        a = {"host.name": host, "container.name": ctr, "container.id": hexid(12)}
        if k == "oom":
            recs.append(log_rec("ERROR", f"Out of memory: Killed process {rnd.randint(1000, 9999)} ({ctr})", a))
        elif k == "disk":
            recs.append(log_rec("ERROR", f"no space left on device /var/lib/{ctr}", a))
        elif k == "throttle":
            recs.append(log_rec("WARN", f"CPU throttling detected container={ctr} throttled_pct={rnd.randint(60, 99)}", a))
        elif k == "debug":
            recs.append(log_rec("DEBUG", f"{ctr} poll cycle id={hexid(8)} items={rnd.randint(0, 50)}", a))
        elif k == "health":
            recs.append(log_rec("INFO", f"{ctr} healthcheck ok", dict(a, **{"event.name": "health"})))
        elif k == "kubelet":
            recs.append(log_rec("INFO", f"kubelet pod sync pod={ctr}-{hexid(5)} status=Running", a))
        elif k == "kernel":
            recs.append(log_rec("INFO", f"eth0: link up speed 10000 Mbps host={host}", a))
        else:
            recs.append(log_rec("INFO", f"{ctr} request handled path=/v1/{rnd.choice(['items', 'users', 'orders'])} "
                                        f"ms={rnd.randint(1, 300)} user={email()}", a))
        if flood and k == "debug":
            recs.extend(log_rec("DEBUG", f"{ctr} verbose dump {hexid(32)}", a) for _ in range(3))
    out.post(OTLP_HTTP, "/v1/logs", {"resourceLogs": [{
        "resource": {"attributes": attrs({"service.name": "infra", "deployment.environment": "demo", "host.name": "infra-collector"})},
        "scopeLogs": [{"scope": {"name": "gen.infra"}, "logRecords": recs}]}]}, "logs", len(recs))
    if tick % 10 == 0:
        t = str(time.time_ns())
        mets = []
        for h in HOSTS:
            hot = inc and h in ("node-02", "node-03")
            cpu = min(0.99, rnd.uniform(0.85, 0.99) if hot else rnd.uniform(0.1, 0.45))
            mem = min(0.99, rnd.uniform(0.9, 0.99) if hot else rnd.uniform(0.3, 0.6))
            dsk = min(0.99, rnd.uniform(0.92, 0.99) if hot else rnd.uniform(0.3, 0.55))
            for name, val in (("system.cpu.utilization", cpu), ("system.memory.utilization", mem),
                              ("system.filesystem.utilization", dsk)):
                mets.append((h, {"name": name, "unit": "1", "gauge": {"dataPoints": [{"timeUnixNano": t, "asDouble": round(val, 3)}]}}))
        for h in HOSTS:
            out.post(OTLP_HTTP, "/v1/metrics", {"resourceMetrics": [{
                "resource": {"attributes": attrs({"host.name": h, "os.type": "linux"})},
                "scopeMetrics": [{"scope": {"name": "gen.infra"}, "metrics": [m for x, m in mets if x == h]}]}]}, "metrics", 3)


# ------------------------------------------------------------------ source: security
BAD_IPS = ["198.51.100.23", "203.0.113.45", "198.51.100.77", "203.0.113.9"]
USERS = ["alice", "bob", "carol", "dave", "svc-backup", "svc-deploy"]


def gen_security(out, faults, mult, tick):
    n = max(1, int(EPS * mult))
    for _ in range(n):
        if rnd.random() < 0.6:  # firewall CEF / UDP
            kind = wpick([(55, "east-west"), (30, "allow-out"), (12, "deny"), (3, "ips")])
            src = int_ip()
            if kind == "east-west":
                dst, act, dpt, sev = int_ip(), "accept", rnd.choice([443, 1433, 445, 389, 53]), 3
            elif kind == "allow-out":
                dst, act, dpt, sev = ext_ip(), "accept", rnd.choice([443, 443, 80, 123]), 3
            elif kind == "deny":
                src, dst, act, dpt, sev = rnd.choice(BAD_IPS + [ext_ip()]), int_ip(), "deny", rnd.choice([22, 3389, 445, 23]), 5
            else:
                src, dst, act, dpt, sev = rnd.choice(BAD_IPS), "10.20.5.15", "block", 443, 8
            ext = (f"src={src} dst={dst} spt={rnd.randint(1024, 65000)} dpt={dpt} proto=6 act={act} "
                   f"cs1Label=policy cs1={rnd.randint(1, 120)} in={rnd.randint(60, 9000)} out={rnd.randint(60, 90000)}")
            out.udp_send(rfc3164(134, "fw01", "firewall", f"CEF:0|Generic|FW-1|1.0|{rnd.randint(10, 19)}|traffic {act}|{sev}|{ext}"))
        else:
            k = wpick([(30, "ok"), (20, "sudo"), (30, "audit"), (10, "fail"), (10, "cron")])
            host = rnd.choice(["srv-app01", "srv-db01", "srv-web01"])
            u = rnd.choice(USERS)
            if k == "ok":
                out.tcp_send(rfc5424(86, host, "sshd", f"Accepted publickey for {u} from {int_ip()} port {rnd.randint(30000, 60000)} ssh2", "1201", "ID47"))
            elif k == "fail":
                out.tcp_send(rfc5424(84, host, "sshd", f"Failed password for {u} from {rnd.choice(BAD_IPS)} port {rnd.randint(30000, 60000)} ssh2", "1202", "ID47"))
            elif k == "sudo":
                out.tcp_send(rfc5424(85, host, "sudo", f"{u} : TTY=pts/0 ; PWD=/home/{u} ; USER=root ; COMMAND=/usr/bin/{rnd.choice(['systemctl', 'apt', 'cat'])}", "2201", "ID49"))
            elif k == "audit":
                out.tcp_send(rfc5424(86, host, "auditd", f"type=SYSCALL msg=audit({int(time.time())}.{rnd.randint(100, 999)}:{rnd.randint(1000, 9999)}) syscall=openat success=yes uid={rnd.randint(0, 1000)} comm=\"{rnd.choice(['cat', 'bash', 'python3'])}\"", "300", "AUDIT"))
            else:
                out.tcp_send(rfc5424(78, host, "CRON", f"({u}) CMD (/usr/local/bin/{rnd.choice(['backup', 'rotate', 'sync'])}.sh)", "3301", "-"))
    if "bruteforce" in faults:
        ip, host = rnd.choice(BAD_IPS), "srv-web01"
        for _ in range(int(8 * mult)):
            out.tcp_send(rfc5424(84, host, "sshd", f"Failed password for {rnd.choice(['root', 'admin', 'alice'])} from {ip} port {rnd.randint(30000, 60000)} ssh2", "1300", "ID47"))
    if "portscan" in faults:
        ip = BAD_IPS[0]
        for p in rnd.sample(range(1, 1024), int(10 * mult)):
            out.udp_send(rfc3164(132, "fw01", "firewall", f"CEF:0|Generic|FW-1|1.0|14|traffic deny|5|src={ip} dst=10.20.5.15 spt={rnd.randint(1024, 65000)} dpt={p} proto=6 act=deny cs1Label=policy cs1=99 in=60 out=0"))
    if "auditclear" in faults and tick % 15 == 0:
        out.tcp_send(rfc5424(81, "srv-db01", "auditd", "type=CONFIG_CHANGE msg=audit log cleared by uid=0 comm=\"auditctl\" res=success", "301", "AUDIT"))
        out.tcp_send(rfc5424(85, "srv-db01", "sudo", "svc-deploy : TTY=pts/1 ; PWD=/tmp ; USER=root ; COMMAND=/bin/chmod 4755 /bin/bash", "2202", "ID49"))


# ------------------------------------------------------------------ source: network
DEVICES = [("sw-core01", "switch"), ("sw-edge01", "switch"), ("rtr-wan01", "router"), ("lb01", "loadbalancer")]
IFACES = {d: [f"Gi1/0/{i}" for i in range(1, 9)] for d, _ in DEVICES}
OCT = {}


def gen_network(out, faults, mult, tick):
    n = max(1, int(EPS * mult))
    incident = "infra_incident" in faults
    for _ in range(n):
        dev, kind = rnd.choice(DEVICES)
        ifc = rnd.choice(IFACES[dev])
        k = wpick([(40, "stp"), (25, "lldp"), (15, "updown"), (10, "bgp"), (10, "config")])
        if incident and rnd.random() < 0.3:
            k = "flap"
        if k == "flap":
            msg = f"%LINK-3-UPDOWN: Interface {ifc}, changed state to {rnd.choice(['down', 'up'])}"
            pri = 187
        elif k == "updown":
            msg = f"%LINEPROTO-5-UPDOWN: Line protocol on Interface {ifc}, changed state to up"
            pri = 189
        elif k == "bgp":
            msg = f"%BGP-5-ADJCHANGE: neighbor {int_ip()} Up"
            pri = 189
        elif k == "config":
            msg = f"%SYS-5-CONFIG_I: Configured from console by {rnd.choice(USERS)} on vty0 ({int_ip()})"
            pri = 189
        elif k == "lldp":
            msg = f"LLDP neighbor {rnd.choice(HOSTS)} on {ifc} refreshed ttl=120"
            pri = 190
        else:
            msg = f"STP: port {ifc} state forwarding vlan {rnd.choice([10, 20, 30])}"
            pri = 190
        out.tcp_send(rfc5424(pri, dev, "netdev", msg, "-", k.upper()))
    if tick % 10 == 0:  # SNMP-poll style JSON over HTTP
        polls = []
        for dev, kind in DEVICES:
            for ifc in IFACES[dev][:4]:
                key = (dev, ifc)
                OCT[key] = OCT.get(key, 0) + rnd.randint(10**5, 10**7)
                down = incident and dev == "sw-edge01" and ifc == "Gi1/0/2"
                polls.append({"timestamp": now().isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                              "device": dev, "device_type": kind, "interface": ifc,
                              "ifOperStatus": "down" if down else "up",
                              "ifInOctets": OCT[key], "ifOutOctets": OCT[key] // 2,
                              "ifInErrors": rnd.randint(500, 3000) if incident else rnd.randint(0, 3),
                              "cpu_pct": rnd.randint(70, 98) if incident and dev == "rtr-wan01" else rnd.randint(5, 40)})
        out.post(HTTP_SRC, "/", polls, "logs", len(polls))


GENS = {"app": gen_app, "infra": gen_infra, "security": gen_security, "network": gen_network}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        with LOCK:
            body = json.dumps(dict(STATS, uptime_s=round(time.time() - STATS["started"], 1))).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


def main():
    gen = GENS[SOURCE]
    out = Out()
    threading.Thread(target=lambda: HTTPServer(("0.0.0.0", STATS_PORT), H).serve_forever(), daemon=True).start()
    print(f"generator source={SOURCE} eps={EPS} seed={SEED} profile={PROFILE}", flush=True)
    tick = 0
    while True:
        start = time.time()
        mult, faults, prof = control()
        gen(out, faults, mult, tick)
        tick += 1
        if tick % 30 == 0:
            print("STATS " + json.dumps({k: STATS[k] for k in ("profile", "logs", "spans", "metrics", "events", "bytes", "post_errors")}), flush=True)
        time.sleep(max(0.0, 1.0 - (time.time() - start)))


if __name__ == "__main__":
    main()
