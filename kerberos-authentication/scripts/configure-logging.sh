#!/usr/bin/env bash

set -Eeuo pipefail

KRB5_CONF="/etc/krb5.conf"
KDC_LOG="/var/log/krb5kdc.log"
ADMIN_LOG="/var/log/kadmin.log"

BACKUP_DIR="/var/backups/kerberos-lab"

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

[[ -f "$KRB5_CONF" ]] || fail "krb5.conf not found."

getent group adm >/dev/null || fail "Group adm not found."

log "Configuring Kerberos logging..."

python3 - "$KRB5_CONF" <<'PY'
import pathlib
import re
import shutil
import tempfile
import os
import stat
import sys
from datetime import datetime

path = pathlib.Path(sys.argv[1])
text = path.read_text()

block = (
    "[logging]\n"
    "    kdc = FILE:/var/log/krb5kdc.log\n"
    "    admin_server = FILE:/var/log/kadmin.log"
)

pattern = re.compile(
    r'(?ms)^\[logging\][ \t]*\n.*?(?=^\[[^\]\r\n]+\][ \t]*$|\Z)'
)

if pattern.search(text):
    updated = pattern.sub(lambda _: block + "\n\n", text, count=1)
else:
    updated = text.rstrip() + "\n\n" + block + "\n"

if updated != text:
    backup_dir = pathlib.Path("/var/backups/kerberos-lab")
    backup_dir.mkdir(parents=True, exist_ok=True)

    timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    shutil.copy2(path, backup_dir / f"krb5.conf.{timestamp}.bak")

    mode = stat.S_IMODE(path.stat().st_mode)

    with tempfile.NamedTemporaryFile(
        mode="w",
        dir=path.parent,
        delete=False
    ) as temp:
        temp.write(updated)
        temp_path = temp.name

    os.chmod(temp_path, mode)
    os.replace(temp_path, path)

    print("[OK] Logging configuration updated.")
else:
    print("[OK] Logging configuration already correct.")
PY

log "Creating log files if necessary..."

touch "$KDC_LOG" "$ADMIN_LOG"

chown root:adm "$KDC_LOG" "$ADMIN_LOG"
chmod 640 "$KDC_LOG" "$ADMIN_LOG"

log "Restarting Kerberos services..."

systemctl restart krb5-kdc.service
systemctl restart krb5-admin-server.service

log "Checking services..."

for service in krb5-kdc krb5-admin-server; do
    systemctl is-active --quiet "$service" \
        || fail "${service} is not running."

    echo "[OK] ${service}: active"
done

log "Checking log files..."

for file in "$KDC_LOG" "$ADMIN_LOG"; do
    [[ -f "$file" ]] || fail "Missing log file: $file"
    [[ -w "$file" ]] || fail "Log file is not writable: $file"

    stat -c '[OK] %A %U:%G %n' "$file"
done

log "Kerberos logging configuration completed."
