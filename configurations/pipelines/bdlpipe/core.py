"""Builds the `bdl-gateway` Bindplane Configuration (JSON, valid YAML for `bindplane apply`).

Design
  sources      bdl-src-otlp (type bindplane_gateway, 4317/4318: edge fleets and generators via the Gateway load balancer), bdl-src-syslog-udp (5514, CEF), bdl-src-syslog-tcp (5515, RFC5424),
               bdl-src-http (8081, JSON)
  per source   parse -> [post-parse] -> enrich -> redact -> [pre-route] -> routes (fan-out)
  per dest     [dest:<type>] overlay processors, plus built-in reduction (noise filter, sampling) on Elasticsearch
  destinations referenced by name only (bdl-dest-<type>), created elsewhere (configurations/destinations/).

Secrets: this library never handles secrets. Destinations carry their own credentials, rendered from .env at
apply time by the destination tooling; the only value baked here is non-secret (customer label).

Insert points (see INSERT_POINTS): overlay callables or JSON files add/replace processors there:
  post-parse            every source, after its parser
  pre-route             every source, after redaction, before routes
  dest:<type>           processors on that destination (elasticsearch, s3, splunk, dynatrace)
  route:<src-id>        override destination list for a source (list of types)
"""
import copy
import json
import os
import re

PREFIX = "bdl-"
CONFIG_NAME = "bdl-gateway"
LAB_LABEL = {"lab": "bindplane-demo-lab"}
INSERT_POINTS = ("post-parse", "pre-route", "dest:<type>", "route:<src-id>")

DEFAULTS = {
    "customer": os.environ.get("CUSTOMER", "demo"),
    "scenario": os.environ.get("SCENARIO", "base"),
    "destinations": ["elasticsearch"],  # enabled destination types, e.g. elasticsearch,s3,splunk,dynatrace
    "reduce": True,                     # noise filter + sampling on the Elasticsearch destination
    "sample": "0.50",                   # drop ratio for low-value INFO logs (valid: 0.0 .. 1.0 step 0.05)
    "drop_debug": False,                # extra live toggle: drop DEBUG on elasticsearch
}

# Telemetry each destination type may receive (matches configurations/destinations/*.yaml telemetry_types).
DEST_TELEMETRY = {
    "elasticsearch": ["logs"],
    "s3": ["logs", "metrics", "traces"],
    "splunk": ["logs", "metrics"],
    "dynatrace": ["logs", "metrics", "traces"],
}
# Which sources may feed which destination (None = all). Conditional routing baseline.
DEST_SOURCES = {
    "splunk": ["bdl-src-syslog-udp", "bdl-src-syslog-tcp", "bdl-src-http"],  # security + network
    "dynatrace": ["bdl-src-otlp"],                                           # app + infra
}


def q(s):
    """OTTL string literal from a raw string (regex backslashes kept)."""
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def p(**kw):
    return [{"name": k, "value": v} for k, v in kw.items()]


def custom(pid, name, key, statements, ctx="log"):
    cfg = {key: {"error_mode": "ignore", "log_statements": [{"context": ctx, "statements": statements}]}}
    return {"id": pid, "displayName": name, "type": "custom",
            "parameters": p(telemetry_types=["Logs"], configuration=json.dumps(cfg, indent=1))}


def sev(debug=None, warn=None, error=None):
    out = []
    for cond, txt, num in ((debug, "DEBUG", "SEVERITY_NUMBER_DEBUG"), (warn, "WARN", "SEVERITY_NUMBER_WARN"),
                           (error, "ERROR", "SEVERITY_NUMBER_ERROR")):
        if cond:
            out += [f'set(severity_text, "{txt}") where {cond}', f'set(severity_number, {num}) where {cond}']
    return out + ['set(severity_text, "INFO") where severity_number == SEVERITY_NUMBER_UNSPECIFIED',
                  'set(severity_number, SEVERITY_NUMBER_INFO) where severity_text == "INFO"']


RX_JSONSTART = r"^[{\[]"
RX_IP = r"from (?P<ip>\d+\.\d+\.\d+\.\d+)"
RX_USER1 = r"(?:for|for invalid user) (?P<user>[\w.-]+) from"
RX_USER2 = r"^(?P<user>[\w.-]+) : TTY"
RX_GEN = r"^gen\."
JSON_BODY = ['merge_maps(cache, body, "upsert") where IsMap(body)',
             'merge_maps(cache, ParseJSON(body), "upsert") where IsString(body) and IsMatch(body, %s)' % q(RX_JSONSTART)]
KEEP = 'set(attributes["bdl.noise"], false)'


# ---------------------------------------------------------------- parsers
def parse_otlp(o):
    return custom("parse", "Classify OTLP logs, tag noise", "transform/bdl_parse_otlp", [
        KEEP,
        'set(attributes["source.name"], instrumentation_scope.name) where attributes["source.name"] == nil',
        f'replace_pattern(attributes["source.name"], {q(RX_GEN)}, "")',
        'set(attributes["bdl.noise"], true) where severity_text == "DEBUG" or attributes["event.name"] == "health"',
        f'set(attributes["bdl.noise"], true) where IsString(body) and IsMatch(body, {q("healthz|healthcheck")})',
        'set(attributes["event.category"], "web") where attributes["http.route"] != nil',
    ])


def parse_cef(o):
    cef = r"CEF:(?P<cef_version>\d+)\|(?P<vendor>[^|]*)\|(?P<product>[^|]*)\|(?P<dev_version>[^|]*)\|(?P<signature>[^|]*)\|(?P<cef_name>[^|]*)\|(?P<cef_severity>[^|]*)\|(?P<ext>.*)"
    return custom("parse", "Parse CEF firewall events", "transform/bdl_parse_cef", [
        KEEP,
        f'merge_maps(cache, ExtractPatterns(attributes["message"], {q(cef)}), "upsert") where attributes["message"] != nil',
        'merge_maps(cache, ParseKeyValue(cache["ext"], "=", " "), "upsert") where cache["ext"] != nil',
        'set(body, attributes["message"]) where attributes["message"] != nil',
        'set(attributes["source.name"], "firewall")',
        'set(attributes["host.name"], attributes["hostname"])',
        'set(attributes["event.code"], cache["signature"])', 'set(attributes["event.action"], cache["act"])',
        'set(attributes["event.category"], "network")',
        'set(attributes["source.ip"], cache["src"])', 'set(attributes["destination.ip"], cache["dst"])',
        'set(attributes["source.port"], Int(cache["spt"]))', 'set(attributes["destination.port"], Int(cache["dpt"]))',
        'set(attributes["rule.id"], cache["cs1"])',
        'set(attributes["source.bytes"], Int(cache["out"]))', 'set(attributes["destination.bytes"], Int(cache["in"]))',
        'set(attributes["bdl.noise"], true) where cache["act"] == "accept"',
        'delete_matching_keys(attributes, "^(message|hostname|appname|priority|facility|severity)$")',
    ] + sev(warn='Int(cache["cef_severity"]) >= 5', error='Int(cache["cef_severity"]) >= 8'))


def parse_syslog5424(o):
    return custom("parse", "Parse RFC5424 auth/audit/network syslog", "transform/bdl_parse_syslog", [
        KEEP,
        'set(body, attributes["message"]) where attributes["message"] != nil',
        'set(attributes["host.name"], attributes["hostname"])', 'set(attributes["process.name"], attributes["appname"])',
        'set(attributes["source.name"], "network") where attributes["appname"] == "netdev"',
        'set(attributes["source.name"], "auth") where attributes["appname"] != "netdev"',
        f'merge_maps(cache, ExtractPatterns(body, {q(RX_IP)}), "upsert") where IsString(body)',
        f'merge_maps(cache, ExtractPatterns(body, {q(RX_USER1)}), "upsert") where IsString(body)',
        f'merge_maps(cache, ExtractPatterns(body, {q(RX_USER2)}), "upsert") where IsString(body)',
        'set(attributes["source.ip"], cache["ip"]) where cache["ip"] != nil',
        'set(attributes["user.name"], cache["user"]) where cache["user"] != nil',
        'set(attributes["event.category"], "authentication") where attributes["appname"] == "sshd"',
        'set(attributes["event.category"], "network") where attributes["appname"] == "netdev"',
        f'set(attributes["event.outcome"], "failure") where IsMatch(body, {q("^Failed password")})',
        f'set(attributes["bdl.noise"], true) where attributes["appname"] == "CRON" or IsMatch(body, {q("^(LLDP|STP)")})',
        'delete_matching_keys(attributes, "^(message|hostname|appname|priority|facility|proc_id|msg_id|version|severity)$")',
    ] + sev(warn=f'IsMatch(body, {q("Failed password|changed state to down")})',
            error=f'IsMatch(body, {q("log cleared|chmod 4755|out of memory")})'))


def parse_http(o):
    ts = 'set(time, Time(cache["timestamp"], "%Y-%m-%dT%H:%M:%S.%LZ")) where cache["timestamp"] != nil'
    return custom("parse", "Parse SNMP-poll style JSON", "transform/bdl_parse_http", JSON_BODY + [
        KEEP, ts,
        'set(attributes["source.name"], "network")',
        'set(attributes["host.name"], cache["device"])', 'set(attributes["network.interface.name"], cache["interface"])',
        'set(attributes["snmp.if_oper_status"], cache["ifOperStatus"])',
        'set(attributes["snmp.if_in_octets"], Int(cache["ifInOctets"]))', 'set(attributes["snmp.if_out_octets"], Int(cache["ifOutOctets"]))',
        'set(attributes["snmp.if_in_errors"], Int(cache["ifInErrors"]))', 'set(attributes["device.cpu_pct"], Int(cache["cpu_pct"]))',
        'set(attributes["event.category"], "network")',
        'set(body, Concat(["snmp poll", cache["device"], cache["interface"], cache["ifOperStatus"]], " ")) where cache["device"] != nil',
        'set(attributes["bdl.noise"], true) where cache["ifOperStatus"] == "up" and Int(cache["ifInErrors"]) < 100 and Int(cache["cpu_pct"]) < 90',
    ] + sev(warn='cache["ifOperStatus"] == "down" or Int(cache["ifInErrors"]) >= 100 or Int(cache["cpu_pct"]) >= 90'))


def enrich(o, sid):
    return custom(f"{sid}-enrich", "Enrich: customer, pipeline, demo marker", "transform/bdl_enrich", [
        f'set(attributes["customer"], {q(o["customer"])})',
        f'set(attributes["bdl.scenario"], {q(o["scenario"])})',
        f'set(attributes["bdl.pipeline"], {q(CONFIG_NAME)})',
        'set(attributes["demo.mock"], true)',
    ])


def redact(sid):
    rules = [(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-z]{2,}", "***@***"),
             (r"\b(?:\d{4}[- ]){3}\d{4}\b", "****-****-****-****")]
    st = []
    for rx, rep in rules:
        st.append(f'replace_all_patterns(attributes, "value", {q(rx)}, {q(rep)})')
        st.append(f'replace_pattern(body, {q(rx)}, {q(rep)}) where IsString(body)')
    return custom(f"{sid}-redact", "Redact PII (email, card number)", "transform/bdl_redact", st)


# ---------------------------------------------------------------- build
def _src(sid, name, typ, params, parser, overlay, o):
    procs = [parser(o)] + overlay.get("post-parse", []) + [enrich(o, sid), redact(sid)] + overlay.get("pre-route", [])
    for pr in procs:  # make ids unique per source
        pr["id"] = pr["id"] if pr["id"].startswith(sid) else f"{sid}-{pr['id']}"
    return {"id": sid, "displayName": name, "type": typ, "parameters": params, "processors": procs}


def _dest_processors(dtype, o, overlay):
    procs = []
    if dtype == "elasticsearch":
        if o["reduce"]:
            procs.append({"id": "es-drop-noise", "displayName": "Reduce: drop noise (health, debug, routine flows)", "type": "filter-by-condition",
                          "parameters": p(telemetry_types=["Logs"], action="exclude", condition={"ottl": 'attributes["bdl.noise"] == true'})})
            if str(o["sample"]) not in ("0", "0.0", "0.00"):
                procs.append({"id": "es-sample-info", "displayName": "Reduce: sample routine INFO logs", "type": "sampling",
                              "parameters": p(condition={"ottl": 'severity_number < SEVERITY_NUMBER_WARN and attributes["source.name"] != "firewall" and attributes["source.name"] != "auth"'},
                                              drop_ratio=f'{float(o["sample"]):.2f}')})
        if o["drop_debug"]:
            procs.append({"id": "es-live-drop-debug", "displayName": "LIVE: drop DEBUG", "type": "filter-by-condition",
                          "parameters": p(telemetry_types=["Logs"], action="exclude", condition={"ottl": 'severity_text == "DEBUG"'})})
    if dtype == "dynatrace":
        procs.append({"id": "dt-cumulative-to-delta", "displayName": "Metrics: cumulative to delta", "type": "cumulative_to_delta",
                      "parameters": p(include_metrics=[], include_match_type="strict", exclude_metrics=[], exclude_match_type="strict",
                                      max_staleness="1h", initial_value="auto")})
    return procs + overlay.get(f"dest:{dtype}", [])


def load_overlay(path):
    """Overlay file: .py with `def overlay(ctx) -> dict` or `OVERLAY = {...}`; or .json. Returns insert-point dict."""
    if not path:
        return {}
    if path.endswith(".json"):
        with open(path) as f:
            return json.load(f)
    ns = {}
    with open(path) as f:
        exec(compile(f.read(), path, "exec"), {"custom": custom, "p": p, "q": q, "sev": sev}, ns)
    if "overlay" in ns:
        return ns["overlay"]({"custom": custom, "p": p, "q": q, "sev": sev})
    return ns.get("OVERLAY", {})


def build_config(opts=None, overlay=None):
    o = dict(DEFAULTS)
    o.update(opts or {})
    overlay = overlay or {}
    dests = [d for d in o["destinations"] if d in DEST_TELEMETRY]
    srcdefs = [
        ("bdl-src-otlp", "Bindplane Gateway source (OTLP gRPC 4317 / HTTP 4318)", "bindplane_gateway",
         p(telemetry_types=["Logs", "Metrics", "Traces"], listen_address="0.0.0.0", grpc_port=4317, http_port=4318), parse_otlp),
        ("bdl-src-syslog-udp", "Syslog UDP 5514 (RFC3164, CEF)", "syslog",
         p(listen_ip="0.0.0.0", listen_port=5514, protocol="rfc3164", connection_type="udp", parse_to="attributes", timezone="UTC",
           data_flow="high", max_log_size="1MiB", async_readers=1, async_processors=3, max_queue_length=100), parse_cef),
        ("bdl-src-syslog-tcp", "Syslog TCP 5515 (RFC5424)", "syslog",
         p(listen_ip="0.0.0.0", listen_port=5515, protocol="rfc5424", connection_type="tcp", parse_to="attributes", timezone="UTC",
           data_flow="high", max_log_size="1MiB", async_readers=1, async_processors=3, max_queue_length=100), parse_syslog5424),
        ("bdl-src-http", "HTTP JSON 8081", "http", p(listen_address="0.0.0.0", http_port=8081, path=""), parse_http),
    ]
    sources = []
    for sid, name, typ, params, parser in srcdefs:
        s = _src(sid, name, typ, params, parser, overlay, o)
        want = {"bdl-src-otlp": ["logs", "metrics", "traces"]}.get(sid, ["logs"])
        routes = {}
        for tel in want:
            targets = overlay.get(f"route:{sid}", dests)
            comps = [f"destinations/{PREFIX}dest-{d}" for d in targets
                     if tel in DEST_TELEMETRY.get(d, []) and (DEST_SOURCES.get(d) is None or sid in DEST_SOURCES[d] or f"route:{sid}" in overlay)]
            if comps:
                routes[tel] = [{"id": "0", "components": comps}]
        s["routes"] = routes
        sources.append(s)
    dest_nodes = []
    for d in dests:
        n = {"id": f"{PREFIX}dest-{d}", "name": f"{PREFIX}dest-{d}"}
        pr = _dest_processors(d, o, overlay)
        if pr:
            n["processors"] = pr
        dest_nodes.append(n)
    cfg = {"apiVersion": "bindplane.observiq.com/v2", "kind": "Configuration",
           "metadata": {"name": CONFIG_NAME, "description": "Bindplane Demo Lab base gateway (sources OTLP/syslog/HTTP, parse, enrich, redact, reduce, fan-out)",
                        "labels": dict(LAB_LABEL, **{"platform": "linux", "agent-type": "observiq-otel-collector", "scenario": o["scenario"]})},
           "spec": {"sources": sources, "destinations": dest_nodes}}  # no selector: the Gateway resource bdl-gateway assigns this config
    return [cfg]


def validate(resources):
    """Safety checks for the apply flow. Returns a list of problems (empty = ok)."""
    bad = []
    for r in resources:
        n = r["metadata"]["name"]
        if not n.startswith(PREFIX):
            bad.append(f"resource {n} lacks prefix {PREFIX}")
        if r["metadata"].get("labels", {}).get("lab") != LAB_LABEL["lab"]:
            bad.append(f"resource {n} lacks label lab={LAB_LABEL['lab']}")
        if r["kind"] != "Configuration" or n != CONFIG_NAME:
            bad.append(f"unexpected resource {r['kind']}/{n}: this library only applies {CONFIG_NAME}")
        txt = json.dumps(r)
        for dn in re.findall(r'destinations/([\w.-]+)', txt):
            if not dn.startswith(PREFIX):
                bad.append(f"route to non-bdl destination {dn}")
        if re.search(r'(?i)(password|token|secret|api[_-]?key)"\s*,\s*"value"\s*:\s*"[^$"]', txt):
            bad.append("possible inlined secret parameter")
    return bad
