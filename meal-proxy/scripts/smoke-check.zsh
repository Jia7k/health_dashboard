#!/usr/bin/env zsh

set -eu
umask 077

tmpdir=""
endpoint=""
bearer=""
wrong_bearer="invalid-smoke-check-token"

cleanup() {
  if [[ -n ${tmpdir:-} && -d ${tmpdir:-} ]]; then
    rm -rf -- "$tmpdir"
  fi
  unset endpoint bearer wrong_bearer tmpdir
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() {
  print -u2 -r -- "FAIL $1"
  exit 1
}

print -nu2 -- "HTTPS meal-proxy base URL: "
IFS= read -r -s endpoint
print -u2
print -nu2 -- "Personal bearer token: "
IFS= read -r -s bearer
print -u2

[[ $endpoint == https://* ]] || fail "endpoint"
endpoint="${endpoint%/}/api/meal-estimate"
[[ -n $bearer ]] || fail "bearer"

tmpdir="$(mktemp -d "${TMPDIR:-/private/tmp}/meal-proxy-smoke.XXXXXX")"
chmod 700 "$tmpdir"

expected_405='{"schemaVersion":1,"error":{"code":"METHOD_NOT_ALLOWED","message":"The request method is not allowed."}}'
expected_401='{"schemaVersion":1,"error":{"code":"AUTH_REQUIRED","message":"Authentication is required."}}'
expected_415='{"schemaVersion":1,"error":{"code":"INVALID_CONTENT_TYPE","message":"The request content type is not supported."}}'
required_headers=(
  "Cache-Control: no-store"
  "X-Content-Type-Options: nosniff"
  "Referrer-Policy: no-referrer"
  "X-Frame-Options: DENY"
)

curl_quote() {
  REPLY=${1//\\/\\\\}
  REPLY=${REPLY//\"/\\\"}
}

request_status() {
  local method="$1"
  local auth="$2"
  local content_type="$3"
  local headers="$4"
  local body="$5"
  local quoted_endpoint quoted_bearer

  : > "$headers"
  : > "$body"
  chmod 600 "$headers" "$body"
  curl_quote "$endpoint"
  quoted_endpoint="$REPLY"
  curl_quote "$bearer"
  quoted_bearer="$REPLY"

  {
    print 'silent'
    print -r -- "url = \"$quoted_endpoint\""
    print -r -- "request = \"$method\""
    print -r -- "dump-header = \"$headers\""
    print -r -- "output = \"$body\""
    print 'write-out = "%{http_code}"'
    print 'connect-timeout = "5"'
    print 'max-time = "15"'
    if [[ $auth == valid ]]; then
      print -r -- "header = \"Authorization: Bearer $quoted_bearer\""
    elif [[ $auth == wrong ]]; then
      print -r -- "header = \"Authorization: Bearer $wrong_bearer\""
    fi
    if [[ $content_type == json ]]; then
      print 'header = "Content-Type: application/json"'
      print 'data = "{}"'
    fi
  } | command curl -q --config - 2>/dev/null
}

assert_headers() {
  local headers="$1"
  local required name value
  for required in "${required_headers[@]}"; do
    name="${required%%:*}"
    value="${required#*: }"
    grep -Eiq "^${name}:[[:space:]]*${value}[[:space:]]*\\r?$" "$headers" || return 1
  done
}

run_case() {
  local label="$1"
  local method="$2"
  local auth="$3"
  local content_type="$4"
  local expected_status="$5"
  local expected_body="$6"
  local headers="$tmpdir/${label}.headers"
  local body="$tmpdir/${label}.body"
  local expected="$tmpdir/${label}.expected"
  local http_status

  http_status="$(request_status "$method" "$auth" "$content_type" "$headers" "$body")" || fail "$label"
  [[ $http_status == "$expected_status" ]] || fail "$label"
  print -rn -- "$expected_body" > "$expected"
  chmod 600 "$expected"
  cmp -s "$body" "$expected" || fail "$label"
  assert_headers "$headers" || fail "$label"
  print -r -- "PASS $label"
}

run_case "unsupported-method" GET none none 405 "$expected_405"
run_case "missing-bearer" POST none none 401 "$expected_401"
run_case "wrong-bearer" POST wrong none 401 "$expected_401"
cmp -s "$tmpdir/missing-bearer.body" "$tmpdir/wrong-bearer.body" || fail "indistinguishable-bearer"
run_case "json-with-valid-bearer" POST valid json 415 "$expected_415"

print -r -- "PASS deployed-smoke-check"
