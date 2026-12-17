#!/usr/bin/env bash

set -Eeuo pipefail

REALM="LAB.TEST"
KDC_HOST="kdc.lab.test"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MODULE_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

SOURCE_DIR="${MODULE_DIR}/kdc"

DATABASE="/var/lib/krb5kdc/principal"
STASH="/etc/krb5kdc/stash"

BACKUP_DIR="/var/backups/kerberos-lab/$(date +%Y%m%d-%H%M%S)"

log() {
    echo "[INFO] $1"
}

fail() {
    echo "[ERROR] $1" >&2
    exit 1
}

if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script with sudo."
fi

if [[ ! -f /etc/os-release ]]; then
    fail "Cannot identify operating system."
fi

source /etc/os-release

if [[ "${ID:-}" != "ubuntu" || "${VERSION_ID:-}" != "22.04" ]]; then
    fail "Ubuntu 22.04 is required."
fi

log "Checking source configuration files..."

for file in krb5.conf kdc.conf kadm5.acl; do
    [[ -f "${SOURCE_DIR}/${file}" ]] \
        || fail "Missing configuration: ${file}"
done

grep -Eq '^[[:space:]]*default_realm[[:space:]]*=[[:space:]]*LAB\.TEST' \
    "${SOURCE_DIR}/krb5.conf" \
    || fail "Incorrect default realm."

grep -Eq '^[[:space:]]*LAB\.TEST[[:space:]]*=' \
    "${SOURCE_DIR}/kdc.conf" \
    || fail "Realm LAB.TEST not found in kdc.conf."

log "Checking hostname resolution..."

getent hosts "${KDC_HOST}" >/dev/null \
    || fail "${KDC_HOST} cannot be resolved."

log "Installing Kerberos configuration..."

install -d -m 755 /etc/krb5kdc

install_config() {
    local source="$1"
    local target="$2"

    if [[ -f "$target" ]] && cmp -s "$source" "$target"; then
        log "Configuration unchanged: ${target}"
        return
    fi

    if [[ -f "$target" ]]; then
        install -d -m 700 "${BACKUP_DIR}"
        cp -a "$target" "${BACKUP_DIR}/"
        log "Backup created for ${target}"
    fi

    install -o root -g root -m 644 "$source" "$target"

    log "Installed: ${target}"
}

install_config \
    "${SOURCE_DIR}/krb5.conf" \
    "/etc/krb5.conf"

install_config \
    "${SOURCE_DIR}/kdc.conf" \
    "/etc/krb5kdc/kdc.conf"

install_config \
    "${SOURCE_DIR}/kadm5.acl" \
    "/etc/krb5kdc/kadm5.acl"

log "Checking Kerberos database..."

if [[ -f "${DATABASE}" ]]; then
    log "Existing Kerberos database detected."
    log "Database initialization skipped."
else
    log "Kerberos database does not exist."

    read -r -p "Initialize realm ${REALM}? [y/N]: " answer

    if [[ ! "$answer" =~ ^[Yy]$ ]]; then
        fail "Realm initialization cancelled."
    fi

    log "Initializing Kerberos realm..."

    /usr/sbin/krb5_newrealm
fi

[[ -f "${DATABASE}" ]] \
    || fail "Kerberos database was not created."

[[ -f "${STASH}" ]] \
    || fail "Kerberos master key stash is missing."

log "Enabling Kerberos services..."

systemctl enable krb5-kdc.service krb5-admin-server.service

log "Restarting Kerberos services..."

systemctl restart krb5-kdc.service
systemctl restart krb5-admin-server.service

log "Checking service status..."

for service in krb5-kdc krb5-admin-server; do
    if ! systemctl is-active --quiet "$service"; then
        systemctl status "$service" --no-pager || true
        fail "${service} is not running."
    fi

    echo "[OK] ${service}: active"
done

log "Kerberos realm configuration completed."
