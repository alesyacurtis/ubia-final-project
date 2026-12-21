#!/usr/bin/env bash
# Creates only new lab directories. Never adjusts an existing share.
set -euo pipefail
fail() { printf 'STOP — %s\n' "$*" >&2; exit 1; }
case "${1:---check}" in
    --check) apply=0 ;;
    --apply) apply=1 ;;
    *) fail 'Usage: bash server/prepare-dirs.sh [--check|--apply]' ;;
esac
(( $# <= 1 )) || fail 'Too many arguments.'
[[ $(hostname -f) == nfs-server.lab.test ]] || fail 'Unexpected server hostname.'
for tool in getent setfacl getfacl stat; do
    command -v "$tool" >/dev/null || fail "Missing $tool."
done
for parent in /srv /srv/nfs; do
    [[ ! -L $parent ]] || fail "Refusing symlink $parent."
    if [[ -e $parent ]]; then
        [[ -d $parent && $(stat -c %u "$parent") == 0 ]] || fail "Review ownership of $parent."
        mode=$(stat -c %a "$parent")
        (( (8#$mode & 0022) == 0 )) || fail "Review write permissions on $parent."
    fi
done
shares=(shared private readonly)
gids=(5001 5002 5001)
modes=(2770 2770 2750)
perms=(rwx rwx r-x)
for share in "${shares[@]}"; do
    path=/srv/nfs/$share
    [[ ! -e $path && ! -L $path ]] || fail "$path exists. No changes made."
done
for pair in nfs_users:5001 nfs_admins:5002; do
    name=${pair%:*}
    gid=${pair#*:}
    [[ $(getent -s sss group "$name" | cut -d: -f3) == "$gid" ]] || fail "SSSD group mismatch for $name."
    [[ $(getent group "$gid" | cut -d: -f1) == "$name" ]] || fail "Unix group mismatch for $gid."
done
if (( ! apply )); then
    echo 'Preflight passed. No files changed. Verify all identities before --apply.'
    exit 0
fi
(( EUID == 0 )) || fail 'Use sudo for --apply.'
umask 022
mkdir -p /srv/nfs
for i in "${!shares[@]}"; do
    path=/srv/nfs/${shares[i]}
    mkdir -m 0700 "$path"
    setfacl -b -k "$path"
    chown "0:${gids[i]}" "$path"
    chmod "${modes[i]}" "$path"
    setfacl -m "d:u::rwx,d:g::${perms[i]},d:o::---" "$path"
    [[ $(stat -c '%u:%g:%a' "$path") == "0:${gids[i]}:${modes[i]}" ]] || fail "Check ownership and mode for $path."
    getfacl -pn "$path"
done
