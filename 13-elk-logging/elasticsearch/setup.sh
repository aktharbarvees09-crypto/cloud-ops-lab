#!/usr/bin/env bash
# setup.sh - runs once in the "setup" container after Elasticsearch is healthy.
# Sets the built-in kibana_system password, creates a least-privilege user for Logstash,
# index templates with explicit field types, and a 7-day retention policy.
set -euo pipefail
es=http://elasticsearch:9200

api() {  # method, path, JSON body
  local code
  code=$(curl -s -o /tmp/resp -w '%{http_code}' -u "elastic:$ELASTIC_PASSWORD" -X "$1" "$es$2" \
    -H 'Content-Type: application/json' -d "$3")
  if [ "$code" -ge 300 ]; then echo "FAILED - $1 $2 returned $code: $(cat /tmp/resp)"; exit 2; fi
  echo "ok  $1 $2"
}

api POST /_security/user/kibana_system/_password "{\"password\": \"$KIBANA_PASSWORD\"}"

# Logstash may only create indices and add documents to nginx-*, linux-* and unparsed-*: nothing else
api PUT /_security/role/logstash_writer '{
  "cluster": ["monitor"],
  "indices": [{"names": ["nginx-*", "linux-*", "unparsed-*"], "privileges": ["create_doc", "create_index", "view_index_metadata"]}]
}'
api PUT /_security/user/logstash_internal "{\"password\": \"$LOGSTASH_PASSWORD\", \"roles\": [\"logstash_writer\"]}"

api PUT /_ilm/policy/lab-logs '{"policy": {"phases": {"hot": {"actions": {}}, "delete": {"min_age": "7d", "actions": {"delete": {}}}}}}'

# Explicit types: a status code must be a number (so ranges like >= 500 work) and an IP must be an IP
api PUT /_index_template/nginx '{
  "index_patterns": ["nginx-*"], "priority": 200,
  "template": {
    "settings": {"number_of_replicas": 0, "index.lifecycle.name": "lab-logs"},
    "mappings": {"properties": {
      "@timestamp": {"type": "date"}, "message": {"type": "text"},
      "source": {"properties": {"address": {"type": "keyword"}}},
      "http": {"properties": {
        "version": {"type": "keyword"},
        "request": {"properties": {"method": {"type": "keyword"}, "referrer": {"type": "keyword"}}},
        "response": {"properties": {"status_code": {"type": "long"}, "body": {"properties": {"bytes": {"type": "long"}}}}}}},
      "url": {"properties": {"original": {"type": "keyword"}}},
      "user_agent": {"properties": {"original": {"type": "keyword"}}},
      "nginx": {"properties": {"request_time": {"type": "float"}}}
    }}
  }
}'
api PUT /_index_template/linux '{
  "index_patterns": ["linux-*"], "priority": 200,
  "template": {
    "settings": {"number_of_replicas": 0, "index.lifecycle.name": "lab-logs"},
    "mappings": {"properties": {
      "@timestamp": {"type": "date"}, "message": {"type": "text"},
      "host": {"properties": {"hostname": {"type": "keyword"}}},
      "process": {"properties": {"name": {"type": "keyword"}, "pid": {"type": "long"}}},
      "system": {"properties": {"message": {"type": "text"}}},
      "user": {"properties": {"name": {"type": "keyword"}}},
      "source": {"properties": {"ip": {"type": "ip"}, "port": {"type": "long"}}},
      "event": {"properties": {"outcome": {"type": "keyword"}}}
    }}
  }
}'
api PUT /_index_template/unparsed '{"index_patterns": ["unparsed-*"], "priority": 200, "template": {"settings": {"number_of_replicas": 0, "index.lifecycle.name": "lab-logs"}}}'

echo "OK - Elasticsearch users, templates and retention policy are ready"
