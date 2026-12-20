#!/usr/bin/env bash
# Read-only check for the dedicated GNS3 server. Run as an ordinary user.
set -euo pipefail
fail() { printf 'STOP — %s\n' "$*" >&2; exit 1; }
ca=/usr/local/share/ca-certificates/ubia-lab-ca.crt
[[ $(hostname -f) == nfs-server.lab.test ]] || fail 'Check the NFS server hostname.'
[[ -s $ca && -r $ca ]] || fail "Missing or unreadable lab CA at $ca"
command -v ldapsearch >/dev/null || fail 'Install ldap-utils.'
export LDAPTLS_CACERT="$ca" LDAPTLS_REQCERT=demand
uri=ldap://kdc.lab.test

# Ask LDAP directly so that cached SSSD records cannot hide an outage.
check_ldap() {
    local filter=$1 rows count
    rows=$(ldapsearch -x -ZZ -LLL -o nettimeout=5 -l 10 -H "$uri" \
        -b 'dc=lab,dc=test' "$filter" 1.1) || fail 'The live StartTLS query failed.'
    count=$(awk '/^dn:/{n++} END{print n+0}' <<<"$rows")
    [[ $count == 1 ]] || fail "Expected one LDAP record for $filter, got $count."
}

check_local() {
    local rc
    if getent -s files "$1" "$2" >/dev/null; then
        fail "Local $1 record for $2. Review the duplicate before integration."
    else
        rc=$?
        [[ $rc == 2 ]] || fail "Local $1 lookup failed with code $rc."
    fi
}

for entry in nfsuser:5001:nfs_users nfsadmin:5002:nfs_admins nfsguest:5003:nfsguest; do
    IFS=: read -r name number group <<<"$entry"
    check_ldap "(&(objectClass=posixAccount)(uid=$name)(uidNumber=$number)(gidNumber=$number))"
    check_ldap "(&(objectClass=posixGroup)(cn=$group)(gidNumber=$number))"
    check_local passwd "$name"
    check_local passwd "$number"
    check_local group "$group"
    check_local group "$number"

    for source in sss default; do
        opts=()
        if [[ $source == sss ]]; then opts=(-s sss); fi
        userrow=$(getent "${opts[@]}" passwd "$name") || fail "$source cannot find $name."
        grouprow=$(getent "${opts[@]}" group "$group") || fail "$source cannot find $group."
        [[ $(cut -d: -f1,3,4 <<<"$userrow") == "$name:$number:$number" ]] || fail "Unexpected $source UID/GID for $name."
        [[ $(cut -d: -f1,3 <<<"$grouprow") == "$group:$number" ]] || fail "Unexpected $source group ID for $group."
    done
    groups=" $(id -G "$name") "
    case "$name" in
        nfsadmin) [[ $groups == *' 5001 '* ]] || fail 'nfsadmin needs nfs_users membership.' ;;
        nfsuser)  [[ $groups != *' 5002 '* ]] || fail 'nfsuser has admin membership.' ;;
        nfsguest) [[ $groups != *' 5001 '* && $groups != *' 5002 '* ]] || fail 'nfsguest belongs to a protected group.' ;;
    esac
    id "$name"
done
printf '%s\n' 'PASS — live LDAP over StartTLS, SSSD and effective Unix IDs agree.'
