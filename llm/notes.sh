#!/usr/bin/env bash
# Store and search notes in cognee (llm/cognee.nix). Installed on strix as
# "notes"; other machines can copy this file. Needs bash, curl and jq, plus:
#   COGNEE_URL            http://strix:8300 (Tailscale) or http://strix.local:8300 (LAN)
#   COGNEE_PASSWORD_FILE  a file holding strix's /run/secrets/cognee_default_password
set -euo pipefail

url=${COGNEE_URL:-http://127.0.0.1:8300}/api/v1
password=${COGNEE_PASSWORD_FILE:-/run/secrets/cognee_default_password}
usage() { echo "usage: notes add FILE... | find WORDS | ask QUESTION | status" >&2; exit 2; }
[ $# -ge 2 ] || [ "${1:-}" = status ] || usage
cmd=$1
shift

# curl reads the password from its file and the token from stdin, so neither
# shows up in the process list. A copied password file may end in a newline.
token=$(tr -d '\r\n' <"$password" | curl -fsS "$url/auth/login" \
  --data-urlencode username=default_user@example.com --data-urlencode password@- | jq -er .access_token)
api() { printf 'Authorization: Bearer %s\n' "$token" | curl -sS --fail-with-body -H @- "$@"; }
search() { # TYPE QUERY JQ_FILTER
  local out
  out=$(jq -n --arg q "$2" --arg t "$1" '{searchType: $t, query: $q, topK: 5, datasets: ["notes"]}' |
    curl -sS --fail-with-body -H "Content-Type: application/json" -H @<(printf 'Authorization: Bearer %s\n' "$token") -d @- "$url/search") ||
    { jq -r '.detail? // .error? // .' <<<"$out" >&2 || true; exit 1; }
  jq -r "$3" <<<"$out"
}

case $cmd in
  add)
    for f in "$@"; do
      [ -r "$f" ] || { echo "notes: cannot read $f" >&2; exit 1; }
      path=${f//\\/\\\\}
      path=${path//\"/\\\"}
      api -F "data=@\"$path\"" -F datasetName=notes -F run_in_background=true "$url/remember" >/dev/null
      echo "added $f"
    done
    ;;
  find) search CHUNKS "$*" '.[].search_result[] | "== \(.document_name)\n\(.text)\n"' ;;
  ask) search GRAPH_COMPLETION "$*" '.[].search_result | if type == "array" then .[] else . end' ;;
  status) # adding any file again retries after a failure
    id=$(api "$url/datasets" | jq -r '.[] | select(.name == "notes") | .id')
    [ -n "$id" ] || { echo "no notes yet"; exit; }
    api "$url/datasets/status?dataset=$id" | jq -r '.[] | tostring | ltrimstr("DATASET_PROCESSING_") | ascii_downcase'
    ;;
  *) usage ;;
esac
