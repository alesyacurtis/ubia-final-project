#!/usr/bin/env bash

set -Eeuo pipefail

REALM="LAB.TEST"
POLICY="strong-users"

HOST_PRINCIPAL="host/kdc.lab.test@${REALM}"
USER_PRINCIPAL="testuser@${REALM}"
ADMIN_PRINCIPAL="admin/admin@${REALM}"

KEYTAB="/etc/krb5kdc/host-kdc.keytab"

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

check_file() {
    if [[ -f "$1" ]]; then
        pass "File exists: $1"
    else
        fail "File missing: $1"
    fi
}

check_service() {
    if systemctl is-active --quiet "$1"; then
        pass "Service active: $1"
    else
        fail "Service inactive: $1"
    fi
}

check_listener() {
    local proto="$1"
    local port="$2"

    if ss -H -lntu | awk \
        -v proto="$proto" -v port="$port" '
        $1 == proto && $5 ~ (":" port "$") { found=1 }
        END { exit(found ? 0 : 1) }'
    then
        pass "${proto} port ${port} listening"
    else
        fail "${proto} port ${port} not listening"
    fi
}

check_principal() {
    local principal="$1"
    local output

    if output="$(/usr/sbin/kadmin.local \
        -q "getprinc ${principal}" 2>&1)" &&
        grep -Fq "Principal: ${principal}" <<< "$output"
    then
        pass "Principal exists: ${principal}"
    else
        fail "Principal missing: ${principal}"
    fi
}

check_policy_assignment() {
    local principal="$1"
    local output

    output="$(/usr/sbin/kadmin.local \
        -q "getprinc ${principal}" 2>&1)" || {
        fail "Cannot inspect policy: ${principal}"
        return
    }

    if grep -Fq "Policy: ${POLICY}" <<< "$output"; then
        pass "Password policy assigned: ${principal}"
    else
        fail "Password policy missing: ${principal}"
    fi
}

echo "========================================"
echo " KERBEROS KDC AUTOMATED VERIFICATION"
echo "========================================"

if [[ "$EUID" -ne 0 ]]; then
    echo "[ERROR] Run with sudo."
    exit 1
fi

echo
echo "=== CONFIGURATION FILES ==="

check_file /etc/krb5.conf
check_file /etc/krb5kdc/kdc.conf
check_file /etc/krb5kdc/kadm5.acl

if grep -Eq 'default_realm[[:space:]]*=[[:space:]]*LAB\.TEST' \
    /etc/krb5.conf; then
    pass "Default realm configured"
else
    fail "Incorrect default realm"
fi

echo
echo "=== KERBEROS SERVICES ==="

check_service krb5-kdc
check_service krb5-admin-server

echo
echo "=== NETWORK PORTS ==="

check_listener tcp 88
check_listener udp 88
check_listener tcp 464
check_listener udp 464
check_listener tcp 749

echo
echo "=== KERBEROS PRINCIPALS ==="

check_principal "$USER_PRINCIPAL"
check_principal "$ADMIN_PRINCIPAL"
check_principal "$HOST_PRINCIPAL"

echo
echo "=== PASSWORD POLICY ==="

policy_output="$(/usr/sbin/kadmin.local \
    -q "get_policy ${POLICY}" 2>&1)" || {
    fail "Cannot read password policy"
    policy_output=""
}

if grep -Fq "Policy: ${POLICY}" <<< "$policy_output"; then
    pass "Password policy exists"

    for value in \
        "Maximum password life: 90 days 00:00:00" \
        "Minimum password length: 12" \
        "Minimum number of password character classes: 3" \
        "Number of old keys kept: 5" \
        "Maximum password failures before lockout: 5" \
        "Password failure count reset interval: 0 days 00:05:00" \
        "Password lockout duration: 0 days 00:15:00"
    do
        if grep -Fq "$value" <<< "$policy_output"; then
            pass "$value"
        else
            fail "Policy mismatch: $value"
        fi
    done
else
    fail "Password policy not found"
fi

check_policy_assignment "$USER_PRINCIPAL"
check_policy_assignment "$ADMIN_PRINCIPAL"

echo
echo "=== SERVICE KEYTAB ==="

check_file "$KEYTAB"

if [[ -f "$KEYTAB" ]]; then
    mode="$(stat -c '%a' "$KEYTAB")"

    if [[ "$mode" == "600" ]]; then
        pass "Keytab permissions: 600"
    else
        fail "Unexpected keytab permissions: $mode"
    fi

    if klist -kte "$KEYTAB" | grep -Fq "$HOST_PRINCIPAL"; then
        pass "Service principal present in keytab"
    else
        fail "Service principal missing from keytab"
    fi
fi

echo
echo "=== KEYTAB AUTHENTICATION ==="

if [[ -f "$KEYTAB" ]]; then
    tmpdir="$(mktemp -d /tmp/kerberos-verify.XXXXXX)"

    if (
        export KRB5CCNAME="FILE:${tmpdir}/ccache"

        kinit -k -t "$KEYTAB" "$HOST_PRINCIPAL" \
            >/dev/null 2>&1 &&
        kvno "$HOST_PRINCIPAL" >/dev/null 2>&1
    ); then
        pass "Keytab authentication: TGT and TGS obtained"
    else
        fail "Keytab authentication failed"
    fi

    rm -rf "$tmpdir"
fi

echo
echo "=== LOG FILES ==="

check_file /var/log/krb5kdc.log
check_file /var/log/kadmin.log

echo
echo "========================================"
echo " VERIFICATION SUMMARY"
echo "========================================"

echo "Passed: $PASS"
echo "Failed: $FAIL"

if (( FAIL > 0 )); then
    echo "[RESULT] VERIFICATION FAILED"
    exit 1
fi

echo "[RESULT] ALL CHECKS PASSED"
