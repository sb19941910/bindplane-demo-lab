"""Scenario overlay example (bdlpipe insert-point API; see configurations/pipelines/overlays/example.py).
Insert points: post-parse, pre-route, dest:<elasticsearch|s3|splunk|dynatrace>, route:bdl-src-<source> (list of destination types).
No customer names here: the customer attribute comes from ${CUSTOMER} in scenario.env.
"""
def overlay(h):
    custom = h["custom"]
    return {
        "post-parse": [custom("example-site", "Example: site tag", "transform/example_site", [
            'set(attributes["site"], "site-a")',
            'set(attributes["site"], "site-b") where IsMatch(attributes["host.name"], "(02|04)$")',
        ])],
        "pre-route": [custom("example-alarm", "Example: alarm flag (WARN and above)", "transform/example_alarm", [
            'set(attributes["alarm"], severity_number >= SEVERITY_NUMBER_WARN)',
        ])],
        "route:bdl-src-syslog-udp": ["elasticsearch"],
    }
