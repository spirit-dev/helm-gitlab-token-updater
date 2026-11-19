#!/bin/sh
# vault-put.sh — write a token value to Vault KV, preserving sibling fields.
# Runs inside the rotator container (Alpine + jq, no vault/curl CLI): uses busybox
# wget against the Vault HTTP API instead of the vault binary.
# Expects: GL_NEW_TOKEN, KV_PATH, VAULT_ADDR, VAULT_TOKEN (or VAULT_TOKEN_FILE)
# No parent-env assumptions; sets its own PATH.

PATH=/usr/local/bin:/usr/bin:/bin
export PATH

# Required
KV_PATH="${KV_PATH:?KV_PATH must be set}"
GL_NEW_TOKEN="${GL_NEW_TOKEN:?GL_NEW_TOKEN must be set}"
VAULT_ADDR="${VAULT_ADDR:?VAULT_ADDR must be set}"

# Auth: prefer direct VAULT_TOKEN, fall back to reading from a file
if [ -z "${VAULT_TOKEN}" ] && [ -n "${VAULT_TOKEN_FILE}" ]; then
  VAULT_TOKEN="$(cat "${VAULT_TOKEN_FILE}")"
fi
VAULT_TOKEN="${VAULT_TOKEN:?VAULT_TOKEN or VAULT_TOKEN_FILE must be set}"

# KV v2 wire path: gitlab/tokens/<name> -> /v1/gitlab/data/tokens/<name>
MOUNT="${KV_PATH%%/*}"
REST="${KV_PATH#*/}"
URL="${VAULT_ADDR}/v1/${MOUNT}/data/${REST}"

TMP="$(mktemp)"
trap 'rm -f "${TMP}"' EXIT

# Read the current record so sibling fields (e.g. a user field synced by
# external-secrets) survive the write.
GET_OUT="$(wget -qS -O "${TMP}" --header "X-Vault-Token: ${VAULT_TOKEN}" "${URL}" 2>&1)" \
  && GET_RC=0 || GET_RC=$?
HTTP_CODE="$(printf '%s\n' "${GET_OUT}" | awk '{for (i=1; i<=NF; i++) if ($i ~ /^HTTP\//) code=$(i+1)} END {print code}')"

if [ "${GET_RC}" -eq 0 ] && [ "${HTTP_CODE}" = "200" ]; then
  # Merge: replace only data.value, keep every other field byte-identical.
  BODY="$(jq --arg v "${GL_NEW_TOKEN}" '{"data": (.data.data | .value = $v)}' "${TMP}")" || {
    echo "vault read for ${KV_PATH}: unparseable response" >&2
    exit 1
  }
  if [ -z "${BODY}" ] || [ "${BODY}" = '{"data":null}' ]; then
    echo "vault read for ${KV_PATH}: no record in 200 response" >&2
    exit 1
  fi
elif [ "${GET_RC}" -ne 0 ] && [ "${HTTP_CODE}" = "404" ]; then
  # Bootstrap: record not seeded yet, write value-only.
  BODY="$(jq -n --arg v "${GL_NEW_TOKEN}" '{"data":{"value":$v}}')"
else
  echo "vault read failed for ${KV_PATH} (HTTP ${HTTP_CODE:-no status}): ${GET_OUT}" >&2
  exit 1
fi

RESP="$(wget -qO- --header "X-Vault-Token: ${VAULT_TOKEN}" \
  --post-data "${BODY}" \
  "${URL}")" || {
  echo "vault write failed for ${KV_PATH}: ${RESP:-no response}" >&2
  exit 1
}
