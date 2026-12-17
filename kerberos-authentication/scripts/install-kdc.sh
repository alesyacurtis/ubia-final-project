#!/usr/bin/env bash

set -Eeuo pipefail

REALM="LAB.TEST"
KDC_HOST="kdc.lab.test"

log() {
    echo "[INFO] $1"
}

fail() {
    echo "[ERROR] $1" >&2
    exit 1
}

# Check administrative privileges
if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script with sudo."
fi

# Check operating system
if [[ ! -f /etc/os-release ]]; then
    fail "Cannot identify operating system."
fi

source /etc/os-release

if [[ "${ID:-}" != "ubuntu" || "${VERSION_ID:-}" != "22.04" ]]; then
    fail "This script is designed for Ubuntu 22.04."
fi

log "Operating system: Ubuntu 22.04"
log "Kerberos Realm: ${REALM}"
log "KDC hostname: ${KDC_HOST}"

# Check debconf utility
command -v debconf-set-selections >/dev/null 2>&1 \
    || fail "debconf-set-selections is not available."

# Preconfigure Kerberos installation
log "Preconfiguring Kerberos packages..."

printf '%s\n' \
    "krb5-config krb5-config/default_realm string ${REALM}" \
    "krb5-config krb5-config/kerberos_servers string ${KDC_HOST}" \
    "krb5-config krb5-config/admin_server string ${KDC_HOST}" \
    | debconf-set-selections

# Update package repositories
log "Updating package repositories..."
apt-get update

# Install MIT Kerberos packages
log "Installing MIT Kerberos 5..."

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    --no-install-recommends \
    krb5-kdc \
    krb5-admin-server \
    krb5-user

# Verify required utilities
log "Checking Kerberos utilities..."

REQUIRED_UTILITIES=(
    /usr/sbin/krb5_newrealm
    /usr/sbin/kdb5_util
    /usr/sbin/kadmin.local
    /usr/sbin/krb5kdc
    /usr/sbin/kadmind
)

for utility in "${REQUIRED_UTILITIES[@]}"; do
    [[ -x "$utility" ]] || fail "Missing utility: $utility"
    echo "[OK] $utility"
done

# Enable services at boot
log "Enabling Kerberos services..."

systemctl enable krb5-kdc.service krb5-admin-server.service

# Start services only if the Kerberos database exists
if [[ -f /var/lib/krb5kdc/principal ]]; then
    log "Existing Kerberos database detected."
    systemctl start krb5-kdc.service
    systemctl start krb5-admin-server.service
else
    log "Kerberos database not initialized."
    log "Run configure-realm.sh after installation."
fi

# Display package versions
log "Installed package versions:"

dpkg-query -W \
    -f='${Package}: ${Version}\n' \
    krb5-kdc \
    krb5-admin-server \
    krb5-user

log "Kerberos installation completed successfully."
