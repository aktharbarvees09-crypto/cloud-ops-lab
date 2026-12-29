"""Write kibana/lab13-dashboard.ndjson: data views, saved searches and the 'Lab 13 - Web and Linux logs' dashboard.
Run it again after changing a panel; the ndjson file is what gets imported into Kibana."""

import json


def obj(type_, id_, attributes, references=(), version="8.9.0"):
    return {
        "type": type_,
        "id": id_,
        "attributes": attributes,
        "references": list(references),
        "coreMigrationVersion": "8.8.0",
        "typeMigrationVersion": version,
    }


def search_source(query, index_ref=True):
    src = {"query": {"query": query, "language": "kuery"}, "filter": []}
    if index_ref:
        src["indexRefName"] = "kibanaSavedObjectMeta.searchSourceJSON.index"
    return json.dumps(src)


objects = [
    obj(
        "index-pattern",
        "nginx-logs",
        {"title": "nginx-*", "name": "Nginx access logs", "timeFieldName": "@timestamp"},
        version="8.0.0",
    ),
    obj(
        "index-pattern",
        "linux-logs",
        {"title": "linux-*", "name": "Linux system logs", "timeFieldName": "@timestamp"},
        version="8.0.0",
    ),
    obj(
        "search",
        "nginx-5xx",
        {
            "title": "Nginx 5xx server errors",
            "columns": [
                "source.address",
                "http.request.method",
                "url.original",
                "http.response.status_code",
                "nginx.request_time",
            ],
            "sort": [["@timestamp", "desc"]],
            "kibanaSavedObjectMeta": {"searchSourceJSON": search_source("http.response.status_code >= 500")},
        },
        [{"name": "kibanaSavedObjectMeta.searchSourceJSON.index", "type": "index-pattern", "id": "nginx-logs"}],
        version="8.0.0",
    ),
    obj(
        "search",
        "ssh-failed",
        {
            "title": "Failed SSH logins",
            "columns": ["host.hostname", "user.name", "source.ip", "source.port"],
            "sort": [["@timestamp", "desc"]],
            "kibanaSavedObjectMeta": {
                "searchSourceJSON": search_source('process.name : "sshd" and event.outcome : "failure"')
            },
        },
        [{"name": "kibanaSavedObjectMeta.searchSourceJSON.index", "type": "index-pattern", "id": "linux-logs"}],
        version="8.0.0",
    ),
]

# Panel 1: requests over time, split by status code (Lens chart stored inside the dashboard)
lens = {
    "title": "Requests by status code",
    "visualizationType": "lnsXY",
    "type": "lens",
    "references": [{"type": "index-pattern", "id": "nginx-logs", "name": "indexpattern-datasource-layer-layer1"}],
    "state": {
        "visualization": {
            "legend": {"isVisible": True, "position": "right"},
            "preferredSeriesType": "bar_stacked",
            "layers": [
                {
                    "layerId": "layer1",
                    "layerType": "data",
                    "seriesType": "bar_stacked",
                    "xAccessor": "time",
                    "accessors": ["count"],
                    "splitAccessor": "status",
                }
            ],
        },
        "query": {"query": "", "language": "kuery"},
        "filters": [],
        "datasourceStates": {
            "formBased": {
                "layers": {
                    "layer1": {
                        "columnOrder": ["status", "time", "count"],
                        "columns": {
                            "status": {
                                "label": "Status code",
                                "dataType": "number",
                                "operationType": "terms",
                                "isBucketed": True,
                                "scale": "ordinal",
                                "sourceField": "http.response.status_code",
                                "params": {
                                    "size": 10,
                                    "orderBy": {"type": "column", "columnId": "count"},
                                    "orderDirection": "desc",
                                },
                            },
                            "time": {
                                "label": "@timestamp",
                                "dataType": "date",
                                "operationType": "date_histogram",
                                "isBucketed": True,
                                "scale": "interval",
                                "sourceField": "@timestamp",
                                "params": {"interval": "auto"},
                            },
                            "count": {
                                "label": "Requests",
                                "dataType": "number",
                                "operationType": "count",
                                "isBucketed": False,
                                "scale": "ratio",
                                "sourceField": "___records___",
                            },
                        },
                        "incompleteColumns": {},
                    }
                }
            }
        },
    },
}
panels = [
    {
        "type": "lens",
        "panelIndex": "p1",
        "gridData": {"x": 0, "y": 0, "w": 48, "h": 14, "i": "p1"},
        "embeddableConfig": {"attributes": lens, "enhancements": {}},
    },
    {
        "type": "search",
        "panelIndex": "p2",
        "gridData": {"x": 0, "y": 14, "w": 24, "h": 15, "i": "p2"},
        "embeddableConfig": {},
        "panelRefName": "panel_p2",
    },
    {
        "type": "search",
        "panelIndex": "p3",
        "gridData": {"x": 24, "y": 14, "w": 24, "h": 15, "i": "p3"},
        "embeddableConfig": {},
        "panelRefName": "panel_p3",
    },
]
objects.append(
    obj(
        "dashboard",
        "lab13-dashboard",
        {
            "title": "Lab 13 - Web and Linux logs",
            "description": "Nginx requests by status code, server errors and failed SSH logins",
            "panelsJSON": json.dumps(panels),
            "optionsJSON": json.dumps({"useMargins": True, "syncColors": False, "hidePanelTitles": False}),
            "timeRestore": True,
            "timeFrom": "now-1h",
            "timeTo": "now",
            "kibanaSavedObjectMeta": {"searchSourceJSON": search_source("", index_ref=False)},
        },
        [
            {"name": "p1:indexpattern-datasource-layer-layer1", "type": "index-pattern", "id": "nginx-logs"},
            {"name": "panel_p2", "type": "search", "id": "nginx-5xx"},
            {"name": "panel_p3", "type": "search", "id": "ssh-failed"},
        ],
    )
)

with open("kibana/lab13-dashboard.ndjson", "w") as f:
    for o in objects:
        f.write(json.dumps(o, separators=(",", ":")) + "\n")
print(f"wrote {len(objects)} saved objects to kibana/lab13-dashboard.ndjson")
