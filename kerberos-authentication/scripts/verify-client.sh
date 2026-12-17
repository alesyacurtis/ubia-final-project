#!/usr/bin/env bash

set -Eeuo pipefail

REALM="LAB.TEST"
KDC_HOST="kdc.lab.test"
USER_PRINCIPAL="testuser@${REALM}"
SERVICE_PRINCIPAL="host/kdc.lab.test@${REALM}"

PASS=0
FAIL=0

pass() {
    PASS=$((PASS + 1))
    echo "[PASS] $1"
}

fail() {
    FAIL=$((FAIL + 1))
    echo "[FAIL] $1"
}

echo "=== KERBEROS CLIENT VERIFICATION ==="

for cmd in kinit klist kvno getent timeout; do
    if command -v "$cmd" >/dev/null 2>&1; then
        pass "Command available: $cmd"
    else
        fail "Command missing: $cmd"
    fi
done

echo
echo "=== CONFIGURATION ==="

if [[ -f /etc/krb5.conf ]]; then
    pass "Kerberos configuration exists"
else
    fail "Missing /etc/krb5.conf"
fi

if grep -Eq 'default_realm[[:space:]]*=[[:space:]]*LAB\.TEST' \
    /etc/krb5.conf; then
    pass "Default realm configured"
else
    fail "Incorrect default realm"
fi

if getent hosts "$KDC_HOST" >/dev/null; then
    pass "KDC hostname resolves"
else
    fail "KDC hostname resolution failed"
fi

echo
echo "=== NETWORK CONNECTIVITY ==="

if timeout 3 bash -c \
    ":</dev/tcp/${KDC_HOST}/88" 2>/dev/null; then
    pass "KDC TCP port 88 reachable"
else
    fail "KDC TCP port 88 unavailable"
fi

echo
echo "=== AUTHENTICATION ==="

tmpdir="$(mktemp -d /tmp/kerberos-client.XXXXXX)"

export KRB5CCNAME="FILE:${tmpdir}/ccache"

cleanup() {
    kdestroy >/dev/null 2>&1 || true
    rm -rf "$tmpdir"
}

trap cleanup EXIT

echo "Enter the testuser password when prompted."

if kinit "$USER_PRINCIPAL"; then
    pass "TGT successfully obtained"
else
    fail "TGT authentication failed"
fi

if klist -s; then

    if klist -e | grep -Fq "krbtgt/${REALM}@${REALM}"; then
        pass "TGT present in credential cache"
    else
        fail "TGT missing"
    fi

    echo
    echo "=== SERVICE TICKET ==="

    if kvno "$SERVICE_PRINCIPAL"; then
        pass "TGS successfully obtained"
    else
        fail "TGS request failed"
    fi

    if klist -e | grep -Fq "$SERVICE_PRINCIPAL"; then
        pass "Service ticket present in cache"
    else
        fail "Service ticket missing"
    fi

    echo
    echo "=== TICKET DETAILS ==="

    klist -e

else
    fail "No valid credential cache; TGS test skipped"
fi

echo
echo "=== FINAL RESULT ==="

echo "Passed: $PASS"
echo "Failed: $FAIL"

if (( FAIL > 0 )); then
    echo "CLIENT VERIFICATION FAILED"
    exit 1
fi

echo "CLIENT VERIFICATION SUCCESSFUL"
