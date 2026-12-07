"""Scenario overlay retail (real bdlpipe insert-point API; see configurations/pipelines/overlays/example.py).
Store/region/channel tagging, loyalty-id masking, low-value logistics logs dropped from Elasticsearch.
Insert points used: post-parse, pre-route, dest:elasticsearch. No customer names: the customer attribute is added by the base enrich step from ${CUSTOMER}.
"""
def overlay(h):
    custom, p = h["custom"], h["p"]

    def drop(pid, name, cond):  # destination-side filter (same shape as the base reduction processors)
        return {"id": pid, "displayName": name, "type": "filter-by-condition",
                "parameters": p(telemetry_types=["Logs"], action="exclude", condition={"ottl": cond})}

    return {
        "post-parse": [custom("rt-store", "Retail: region and channel", "transform/rt_store", [
            'set(attributes["retail.region"], "emea")',
            'set(attributes["retail.region"], "amer") where IsMatch(attributes["host.name"], "(03|04)$")',
            'set(attributes["retail.region"], "apac") where IsMatch(attributes["host.name"], "(05|06)$")',
            'set(attributes["retail.channel"], "pos") where IsMatch(resource.attributes["service.name"], "^(checkout|payment|cart)$")',
            'set(attributes["retail.channel"], "ecommerce") where IsMatch(resource.attributes["service.name"], "^(frontend|productcatalog|recommendation)$")',
            'set(attributes["retail.channel"], "logistics") where resource.attributes["service.name"] == "shipping"',
            'set(attributes["retail.channel"], "store-it") where attributes["retail.channel"] == nil',
        ])],
        "pre-route": [custom("rt-mask", "Retail: mask loyalty card ids (LC-########)", "transform/rt_mask", [
            'replace_all_patterns(attributes, "value", "LC-\\\\d{8}", "LC-********")',
            'replace_pattern(body, "LC-\\\\d{8}", "LC-********") where IsString(body)',
        ])],
        "dest:elasticsearch": [drop("rt-es-drop-logistics", "Retail: drop routine logistics logs from Elasticsearch",
                                    'attributes["retail.channel"] == "logistics" and severity_number < SEVERITY_NUMBER_WARN')],
    }
