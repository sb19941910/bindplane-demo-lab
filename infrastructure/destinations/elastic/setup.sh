#!/bin/sh
# Idempotent Elastic setup (runs in curl container). Usage: setup.sh es|kibana
set -e
ES=http://elasticsearch:9200; KB=http://kibana:5601; A="elastic:$ELASTIC_PASSWORD"
c() { curl -sf -u "$A" -H 'Content-Type: application/json' -H 'kbn-xsrf: bdl' "$@" >/dev/null; echo "ok: $*" | cut -c1-110; }
case "$1" in
es)
  c -X POST $ES/_security/user/kibana_system/_password -d "{\"password\":\"$ELASTIC_PASSWORD\"}"
  c -X PUT $ES/_ilm/policy/bdl-logs --data-binary @/elastic/ilm-bdl-logs.json
  c -X PUT $ES/_index_template/bdl-logs --data-binary @/elastic/template-bdl-logs.json ;;
kibana)
  for v in "bdl-logs:logs-bdl*" "bdl-all:logs-*"; do
    id=${v%%:*}; pat=${v#*:}
    # 409 = exists: treat as ok
    code=$(curl -s -o /dev/null -w '%{http_code}' -u "$A" -H 'Content-Type: application/json' -H 'kbn-xsrf: bdl' \
      -X POST $KB/api/data_views/data_view \
      -d "{\"override\":true,\"data_view\":{\"id\":\"$id\",\"title\":\"$pat\",\"name\":\"$id\",\"timeFieldName\":\"@timestamp\"}}")
    [ "$code" = 200 ] || { echo "data view $id failed: HTTP $code"; exit 1; }
    echo "ok: data view $id ($pat)"
  done ;;
*) echo "usage: $0 es|kibana"; exit 2 ;;
esac
echo "elastic setup $1 done"
