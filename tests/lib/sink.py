"""Standalone stand-in for the managed gateway: accepts OTLP/HTTP (4318), generic HTTP (8081),
syslog UDP 5514 and TCP 5515, counts requests/bytes/log records, exposes counters on :9200 /stats (JSON)."""
import json, socket, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
C = {"http_4318_req": 0, "http_4318_logs": 0, "http_4318_spans": 0, "http_4318_metrics": 0, "http_8081_req": 0,
     "udp_5514": 0, "tcp_5515_lines": 0, "bytes": 0}
L = threading.Lock()
def inc(k, n=1):
    with L: C[k] += n
def mk(port):
    class H(BaseHTTPRequestHandler):
        def do_POST(self):
            b = self.rfile.read(int(self.headers.get("Content-Length", 0) or 0)); inc("bytes", len(b))
            inc(f"http_{port}_req")
            if port == 4318:
                try:
                    d = json.loads(b)
                    for key, sig, inner in (("resourceLogs", "logs", "scopeLogs"), ("resourceSpans", "spans", "scopeSpans"), ("resourceMetrics", "metrics", "scopeMetrics")):
                        for r in d.get(key, []):
                            for s in r.get(inner, []):
                                inc(f"http_4318_{sig}", len(s.get("logRecords", s.get("spans", s.get("metrics", [])))))
                except Exception:
                    pass
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(b"{}")
        def log_message(self, *a): pass
    return H
def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", 5514))
    while True:
        b, _ = s.recvfrom(65535); inc("udp_5514"); inc("bytes", len(b))
def tcp():
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", 5515)); s.listen(16)
    def conn(c):
        buf = b""
        while True:
            d = c.recv(65536)
            if not d: break
            inc("bytes", len(d)); buf += d
            while b"\n" in buf:
                _, buf = buf.split(b"\n", 1); inc("tcp_5515_lines")
    while True:
        c, _ = s.accept(); threading.Thread(target=conn, args=(c,), daemon=True).start()
class Stats(BaseHTTPRequestHandler):
    def do_GET(self):
        with L: b = json.dumps(C).encode()
        self.send_response(200); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
for p in (4318, 8081):
    threading.Thread(target=ThreadingHTTPServer(("0.0.0.0", p), mk(p)).serve_forever, daemon=True).start()
threading.Thread(target=ThreadingHTTPServer(("0.0.0.0", 9200), Stats).serve_forever, daemon=True).start()
threading.Thread(target=udp, daemon=True).start(); threading.Thread(target=tcp, daemon=True).start()
print("sink ready", flush=True)
while True: time.sleep(3600)
