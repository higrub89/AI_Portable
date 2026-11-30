#!/bin/sh
set -eu

API_URL="${AI_API_URL:-http://127.0.0.1:8080/v1/chat/completions}"

if [ "$#" -gt 0 ]; then
    PROMPT="$*"
elif [ ! -t 0 ]; then
    PROMPT="$(cat)"
else
    printf 'Usage: sh api_client.sh "Your prompt here"\n' >&2
    exit 1
fi

command -v curl >/dev/null 2>&1 || {
    printf 'api_client.sh: error: curl is required\n' >&2
    exit 1
}

# JSON-escape prompt using POSIX awk
ESCAPED_PROMPT="$(printf '%s' "$PROMPT" | awk '
BEGIN { ORS="" }
{
    gsub(/\\/, "\\\\")
    gsub(/"/, "\\\"")
    gsub(/\t/, "\\t")
    gsub(/\r/, "")
    if (NR > 1) printf "\\n"
    printf "%s", $0
}')"

PAYLOAD=$(printf '{"model":"local","temperature":0.2,"max_tokens":512,"messages":[{"role":"user","content":"%s"}]}' "$ESCAPED_PROMPT")

RESPONSE="$(curl -fsS "$API_URL" -H "Content-Type: application/json" -d "$PAYLOAD")"

if command -v jq >/dev/null 2>&1; then
    printf '%s\n' "$RESPONSE" | jq -r '.choices[0].message.content'
elif command -v python3 >/dev/null 2>&1; then
    printf '%s\n' "$RESPONSE" | python3 -c 'import json,sys; print(json.load(sys.stdin)["choices"][0]["message"]["content"])'
else
    printf '%s\n' "$RESPONSE"
fi
