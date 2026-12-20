#!/usr/bin/env bash
# Read-only check. Inspects the exact mount points, including protocol and protection.
set -euo pipefail
fail() { printf 'STOP — %s\n' "$*" >&2; exit 1; }
(( $# <= 1 )) || fail "Too many arguments."
profile=${1:-krb5p}
[[ $profile == sys || $profile == krb5p ]] || fail 'Choose sys or krb5p.'
for share in shared private readonly; do
    target=/mnt/nfs/$share
    row=$(findmnt -rn -M "$target" -t nfs,nfs4 -o SOURCE,OPTIONS) || fail "No NFS mount at $target."
    [[ $row != *$'\n'* ]] || fail "Multiple mounts at $target."
    read -r source flags <<<"$row"
    case "$source" in
        "nfs-server.lab.test:/srv/nfs/$share") ;;
        "192.168.56.30:/srv/nfs/$share"|"nfs-server:/srv/nfs/$share")
            [[ $profile == sys ]] || fail "Use the server FQDN for $target." ;;
        *) fail "Unexpected source $source." ;;
    esac
    mode=rw
    if [[ $share == readonly ]]; then mode=ro; fi
    for expected in vers=4.2 "sec=$profile" "$mode"; do
        [[ ,$flags, == *",$expected,"* ]] || fail "Missing $expected on $target."
    done
    printf 'OK  %s  %s  vers=4.2 sec=%s %s\n' "$target" "$source" "$profile" "$mode"
done
