"""Example scenario overlay (copy to scenarios/<name>/pipeline.overlay.py).
Return a dict of insert points -> list of processors. `custom`, `p`, `q`, `sev` helpers are provided.
Insert points: post-parse, pre-route, dest:<type>, route:<source-id> (list of destination types).
"""
def overlay(h):
    custom, p = h["custom"], h["p"]
    return {
        "post-parse": [custom("example-tag", "Example: tag records", "transform/example_tag",
                              ['set(attributes["example.overlay"], true)'])],
        "dest:elasticsearch": [],
    }
