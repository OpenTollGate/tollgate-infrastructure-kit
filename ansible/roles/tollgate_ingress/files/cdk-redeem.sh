#!/bin/sh
# cdk-redeem.sh — CommandCashuGateway adapter for the real Cashu mint.
#
# The control plane calls this with the token in CASHU_TOKEN and the receipt
# total in CASHU_AMOUNT_MSAT. It validates that the token belongs to the
# allowed mint, checks the face value, claims it into the control plane's
# wallet (so the same token cannot be spent twice), and prints the JSON object
# the gateway expects. Secrets arrive through the environment, never argv.
set -eu

token="${CASHU_TOKEN:-}"
requested_msat="${CASHU_AMOUNT_MSAT:-0}"
cdk_cli="${CDK_CLI:-cdk-cli}"
wallet="${CDK_WALLET:?CDK_WALLET is required}"
allowed_mint="${ALLOWED_MINT:?ALLOWED_MINT is required}"

fail() {
    detail="$(printf '%s' "$1" | tr '"' "'" | tr '\n' ' ')"
    printf '{"ok":false,"detail":"%s"}\n' "$detail"
    exit 0
}

[ -n "$token" ] || fail "empty token"
case "$requested_msat" in
    ''|*[!0-9]*) fail "invalid amount_msat" ;;
esac
[ -x "$cdk_cli" ] || fail "cdk-cli not found at $cdk_cli"

decoded="$("$cdk_cli" -w "$wallet" decode-token "$token" 2>/dev/null || true)"
[ -n "$decoded" ] || fail "invalid token"
token_mint="$(printf '%s\n' "$decoded" | sed -n 's/^[[:space:]]*"m": "\([^"]*\)".*/\1/p' | head -1)"
[ "$token_mint" = "$allowed_mint" ] || fail "unexpected mint: $token_mint"
token_sat="$(printf '%s\n' "$decoded" | sed -n 's/^[[:space:]]*"a": \([0-9][0-9]*\).*/\1/p' | awk '{s+=$1} END{print s+0}')"
[ "${token_sat:-0}" -gt 0 ] || fail "token has no value"
need_sat=$(( (requested_msat + 999) / 1000 ))
[ "$token_sat" -ge "$need_sat" ] || fail "insufficient token: have ${token_sat} sat, need ${need_sat} sat"

out="$("$cdk_cli" -w "$wallet" receive --allow-untrusted "$token" 2>&1 || true)"
received_sat="$(printf '%s\n' "$out" | sed -n 's/^Received: \([0-9][0-9]*\).*/\1/p' | tail -1)"
[ -n "$received_sat" ] || fail "receive failed: $(printf '%s' "$out" | cut -c1-200)"
[ "$received_sat" -ge "$need_sat" ] || fail "received ${received_sat} sat, need ${need_sat} sat"

printf '{"ok":true,"mint":"%s","amount_msat":%s,"detail":"cdk receive %s sat"}\n' \
    "$token_mint" "$(( received_sat * 1000 ))" "$received_sat"
