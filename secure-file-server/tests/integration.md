# Shared lab verification checklist

These checks remain pending. Use the same GNS3 machines throughout the comparison. Record the test time, hostnames, security mode, command and actual output for each result. Preserve only the lab evidence needed for review.

## Identity and transport

- [ ] Server. Record a successful `bash tests/check-directory.sh` with all three users. Resolve local UID and GID conflicts first.
- [ ] Server. Save `sudo exportfs -v` and `sudo getfacl -pn /srv/nfs/{shared,private,readonly}`. Compare each group and mode with the [server table](../README.md).
- [ ] Client. Record `nfsstat -m` and `bash client/check-mounts.sh krb5p` for all three mounts.
- [ ] Client. In each user's own session confirm the Unix identity and a valid Kerberos ticket. After an NFS operation, inspect `klist` for the service ticket. Keep credentials and keytab contents private.

## Per-user operations

Use the matching user's session on the client. Each successful `mktemp` creates a unique empty test file and prints its name. Remove only the files created for this test afterward. A connection or ticket error does not count as a successful denial.

| User | Command | Expected result | Observed |
|---|---|---|---|
| nfsuser | `mktemp /mnt/nfs/shared/user.XXXXXXXX` | Created | Pending |
| nfsuser | `mktemp /mnt/nfs/private/user.XXXXXXXX` | Permission denied | Pending |
| nfsadmin | `mktemp /mnt/nfs/private/admin.XXXXXXXX` | Created | Pending |
| nfsadmin | `mktemp /mnt/nfs/shared/admin.XXXXXXXX` | Created | Pending |
| nfsguest | `ls /mnt/nfs/shared` | Permission denied | Pending |
| nfsuser | `ls /mnt/nfs/readonly` | Directory listing succeeds | Pending |
| nfsuser | `mktemp /mnt/nfs/readonly/user.XXXXXXXX` | Read-only file system | Pending |

## File contents and performance

- [ ] Capture traffic for a successful test write on the lab interface. Use the [baseline marker and filter](baseline.md). In the nfsuser session, write into a fresh file on the verified share and check its contents. The example removes only that temporary file.

```bash
(
    set -eu
    file=$(mktemp /mnt/nfs/shared/marker.XXXXXXXX)
    printf '%s\n' 'KERBEROS_PROJECT_UNENCRYPTED_TEST_2026' > "$file"
    cat "$file"
    rm -- "$file"
)
```

- [ ] Check that the capture covers the write and the packets belong to the right client and server. Record the mount mode and RPC privacy indication. An empty marker search alone cannot establish confidentiality.
- [ ] Compare `sec=sys` and `sec=krb5p` only in an isolated lab. Use one profile at a time, verify the active exports and mounts, then repeat the [same workload](../benchmarks/README.md) with the same cache policy. For Kerberos use the nfsuser login session with a valid ticket. The baseline command block deliberately rejects a protected mount.
- [ ] Report individual bandwidth measurements, errors and the range for each operation. Quantify the change only after both sets of valid measurements exist.
