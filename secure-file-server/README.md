# NFSv4.2 file server

Ilyas Abdulkayumov, Unix-Based Internet Applications

The VirtualBox client could create files in the directories assigned to its groups. A guest could neither list nor write to the shared directory. Wireshark still showed the contents of a test write with `sec=sys`. The proposed GNS3 setup retains the same directory permissions and requests Kerberos privacy with `sec=krb5p`.

| Environment | Status | Evidence or next check |
|---|---|---|
| VirtualBox, local identities, `sec=sys` | Tested | [Access and packet capture](tests/baseline.md), [six fio jobs](benchmarks/README.md) |
| GNS3, LDAP and SSSD | Awaiting a shared network test | Check live StartTLS records and Unix IDs |
| GNS3, Kerberos and `sec=krb5p` | Configuration proposed | Confirm mounts, per-user access and payload protection |

The VirtualBox server resolved `kdc.lab.test` to `192.168.56.10`. Its connection to TCP 389 failed with `No route to host`. The matching IDs in our two configurations do not establish a live LDAP connection.

## Existing VirtualBox baseline

The server accepts only `192.168.56.40` for these three exports. All directories belong to root and have setgid and default ACLs. The group column identifies the directory's owning group. Other users have no permissions.

| Server directory | Group | GID | Mode | Export |
|---|---|---:|---:|---|
| `/srv/nfs/shared` | nfs_users | 5001 | 2770 | Read and write |
| `/srv/nfs/private` | nfs_admins | 5002 | 2770 | Read and write |
| `/srv/nfs/readonly` | nfs_users | 5001 | 2750 | Read only |

[Export rules](server/baseline.exports), [numeric ACLs](server/acl.txt) and [active exports](tests/exports-status.txt) come from commit `d7e51d0`. Keep these records in the repository. The protected lab uses a separate export file.

## Deploy on the shared GNS3 lab

Use a fresh Ubuntu NFS server on the same isolated LAN as the existing KDC and client. Run the commands from the repository's `secure-file-server` directory on the indicated machine. Review each check before proceeding. Stop on errors. Keep private keys, keytabs, passwords, ticket caches and raw packet captures out of Git.

### 1. Verify network settings on the new server

| Role | Hostname | IPv4 |
|---|---|---|
| Kerberos KDC and OpenLDAP | kdc.lab.test | 192.168.56.10 |
| NFS server | nfs-server.lab.test | 192.168.56.30 |
| GNS3 client | client.lab.test | 192.168.56.40 |

Assign `192.168.56.30/24` on the lab interface. Compare name resolution with [hosts.example](server/hosts.example). Preserve existing system entries. The original VirtualBox client used the name `nfs-client.lab.test`. In GNS3 use the name that matches the existing client keytab.

```bash
hostname -f
ip -br address
getent ahostsv4 kdc.lab.test
ip route get 192.168.56.10
nc -zv -w 5 kdc.lab.test 389
nc -zv -w 5 kdc.lab.test 88
timedatectl status
```

Check the server FQDN and source address against the table. Both TCP checks must succeed. Verify time synchronization across all three machines. If the KDC is unreachable, check the VM links, IP addresses and firewall rules before changing SSSD.

### 2. Check the directory on the new server

Follow [section 5 of the LDAP instructions](https://github.com/alesyacurtis/ubia-final-project/blob/feature/ldap-unix-auth/ldap/README.md) from the root of the LDAP checkout. Confirm the lab CA fingerprint with its owner and use the public CA certificate at `/usr/local/share/ca-certificates/ubia-lab-ca.crt`. Install the server template `sssd-nss.conf` only after a live StartTLS query succeeds. Keep the PAM configuration on the client.

Return to this directory and run the read-only check. It queries LDAP directly, checks SSSD and the effective Unix lookups, and reports conflicting local accounts or groups. For conflicts, use a clean VM or review account migration with the team.

```bash
bash tests/check-directory.sh
```

| User | UID | Primary group and GID | Additional lab group |
|---|---:|---|---|
| nfsuser | 5001 | nfs_users (5001) | None |
| nfsadmin | 5002 | nfs_admins (5002) | nfs_users (5001) |
| nfsguest | 5003 | nfsguest (5003) | None |

### 3. Prepare empty directories on the new server

Run this step only on the fresh server after the directory check passes. Use realm `LAB.TEST` and the team's Kerberos client configuration. The default script invocation performs a read-only check. It refuses existing shares and symlinks.

```bash
sudo apt update
sudo apt install nfs-kernel-server acl krb5-user
bash server/prepare-dirs.sh --check
```

After reviewing the results, explicitly request creation. Compare the printed ACLs with the baseline. If an operation fails midway, inspect any created directories before continuing.

```bash
sudo bash server/prepare-dirs.sh --apply
sudo getfacl -pn /srv/nfs/{shared,private,readonly}
```

### 4. Enable protected exports on the new server

Arrange for the KDC administrator to provision the service principal `nfs/nfs-server.lab.test@LAB.TEST` in the server's root-owned `/etc/krb5.keytab` with mode 0600. Check the principal name and file permissions locally. Review any existing export entries for these paths. Only one profile should be active.

```bash
sudo klist -k /etc/krb5.keytab
sudo stat -c '%U %G %a' /etc/krb5.keytab
sudo exportfs -v
```

If the principal is missing, the permissions differ or an export already exists, stop and resolve this first. Restrict inbound NFS traffic on the lab interface to TCP 2049 from `192.168.56.40`. On a dedicated server with no conflicting export rules, install the [protected profile](server/kerberos.exports).

```bash
sudo install -d -m 0755 /etc/exports.d
sudo install -m 0644 server/kerberos.exports /etc/exports.d/ubia.exports
sudo systemctl restart nfs-server
sudo exportfs -rav
sudo exportfs -v
```

Verify `sec=krb5p`, `root_squash`, the single client IP and the expected read/write mode on **each** path. Keep the `sec=sys` reference file outside the active export directories.

### 5. Mount and verify on client.lab.test

Use the existing Kerberos client with `nfs-common` installed and its own `host/client.lab.test@LAB.TEST` keytab entry. Confirm the target directories are empty, unmounted and free of symlinks. Check that the server FQDN resolves to `192.168.56.30`.

```bash
getent ahostsv4 nfs-server.lab.test
sudo klist -k
findmnt -t nfs,nfs4
```

On the clean client, mount with the server FQDN and verify all three exact mount points.

```bash
sudo mkdir -p /mnt/nfs/{shared,private,readonly}
sudo mount -t nfs -o vers=4.2,sec=krb5p,rw nfs-server.lab.test:/srv/nfs/shared /mnt/nfs/shared
sudo mount -t nfs -o vers=4.2,sec=krb5p,rw nfs-server.lab.test:/srv/nfs/private /mnt/nfs/private
sudo mount -t nfs -o vers=4.2,sec=krb5p,ro nfs-server.lab.test:/srv/nfs/readonly /mnt/nfs/readonly
bash client/check-mounts.sh krb5p
```

For the original VirtualBox client the corresponding read-only check is `bash client/check-mounts.sh sys`. The script only inspects mounts.

### 6. Record the integrated results

Log in separately as each test user. Check `id` and `klist` in that user's session before testing. Confirm that each user has a valid ticket for the right principal. Record the exact result of each operation in the [integration checklist](tests/integration.md).

See [Ubuntu NFS with Kerberos](https://ubuntu.com/server/docs/how-to/networking/install-nfs/), [Linux export options](https://man7.org/linux/man-pages/man5/exports.5.html) and [RPC client credentials](https://man7.org/linux/man-pages/man8/rpc.gssd.8.html).
