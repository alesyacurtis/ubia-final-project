#!/usr/bin/env bash

set -Eeuo pipefail

REALM="LAB.TEST"
POLICY="strong-users"

ADMIN_PRINCIPAL="admin/admin@${REALM}"
USER_PRINCIPAL="testuser@${REALM}"
HOST_PRINCIPAL="host/kdc.lab.test@${REALM}"

DATABASE="/var/lib/krb5kdc/principal"

log() {
    echo "[INFO] $1"
}

fail() {
    echo "[ERROR] $1" >&2
    exit 1
}

run_kadmin() {
    /usr/sbin/kadmin.local -q "$1"
}

if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script with sudo."
fi

if [[ ! -f "$DATABASE" ]]; then
    fail "Kerberos database not found. Configure the realm first."
fi

[[ -x /usr/sbin/kadmin.local ]] \
    || fail "kadmin.local is not installed."

log "Checking Kerberos policy..."

policy_output="$(run_kadmin "get_policy ${POLICY}" 2>&1 || true)"

if grep -Fq "Policy: ${POLICY}" <<< "$policy_output"; then
    log "Policy ${POLICY} already exists."
else
    log "Creating policy ${POLICY}..."

    run_kadmin "add_policy -maxlife 90d -minlength 12 -minclasses 3 -history 5 -maxfailure 5 -failurecountinterval 5m -lockoutduration 15m ${POLICY}"
fi

# Verify all required policy parameters.
policy_output="$(run_kadmin "get_policy ${POLICY}" 2>&1)"

REQUIRED_POLICY_VALUES=(
    "Maximum password life: 90 days 00:00:00"
    "Minimum password length: 12"
    "Minimum number of password character classes: 3"
    "Number of old keys kept: 5"
    "Maximum password failures before lockout: 5"
    "Password failure count reset interval: 0 days 00:05:00"
    "Password lockout duration: 0 days 00:15:00"
)

for value in "${REQUIRED_POLICY_VALUES[@]}"; do
    if ! grep -Fq "$value" <<< "$policy_output"; then
        fail "Password policy validation failed: ${value}"
    fi
done

log "Password policy validated successfully."

ensure_password_principal() {
    local principal="$1"
    local output

    output="$(run_kadmin "getprinc ${principal}" 2>&1 || true)"

    if grep -Fq "Principal: ${principal}" <<< "$output"; then
        log "Principal already exists: ${principal}"

        if grep -Fq "Policy: ${POLICY}" <<< "$output"; then
            log "Password policy already assigned."
        else
            log "Assigning password policy..."
            run_kadmin "modprinc -policy ${POLICY} ${principal}"
        fi

    elif grep -qi "does not exist" <<< "$output"; then
        log "Creating password-based principal: ${principal}"
        log "You will be prompted to enter a password."

        run_kadmin "addprinc -policy ${POLICY} ${principal}"

    else
        fail "Unable to determine principal state: ${principal}"
    fi
}

ensure_random_principal() {
    local principal="$1"
    local output

    output="$(run_kadmin "getprinc ${principal}" 2>&1 || true)"

    if grep -Fq "Principal: ${principal}" <<< "$output"; then
        log "Service principal already exists: ${principal}"
    elif grep -qi "does not exist" <<< "$output"; then
        log "Creating service principal with random key..."
        run_kadmin "addprinc -randkey ${principal}"
    else
        fail "Unable to determine principal state: ${principal}"
    fi
}

log "Checking administrative principal..."
ensure_password_principal "$ADMIN_PRINCIPAL"

log "Checking user principal..."
ensure_password_principal "$USER_PRINCIPAL"

log "Checking KDC host principal..."
ensure_random_principal "$HOST_PRINCIPAL"

log "Verifying resulting principals..."

run_kadmin "getprinc ${ADMIN_PRINCIPAL}"
run_kadmin "getprinc ${USER_PRINCIPAL}"
run_kadmin "getprinc ${HOST_PRINCIPAL}"

log "Principal configuration completed successfully."
