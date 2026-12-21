# Kerberos File Server

**Team 6 · Unix-Based Internet Applications · Innopolis University · M26-SNE-01**

A three-VM Ubuntu lab for centralized Linux login and protected file access. MIT Kerberos authenticates users and issues tickets. OpenLDAP supplies POSIX identities and group membership through SSSD. NFSv4.2 uses those identities to enforce file permissions and protects network traffic with Kerberos privacy (`sec=krb5p`).

## Shared GNS3 testbed

```mermaid
flowchart LR
    Client["Linux client<br/>SSSD and PAM"]
    KDC["MIT Kerberos KDC<br/>and OpenLDAP"]
    NFS["NFSv4.2 server<br/>SSSD and filesystem ACLs"]
    Client -->|Kerberos tickets and LDAP StartTLS| KDC
    NFS -->|LDAP StartTLS identity lookup| KDC
    Client -->|NFSv4.2 with sec=krb5p| NFS
```

| VM | Lab IP | Role |
| --- | --- | --- |
| `kdc.lab.test` | `192.168.56.10` | Kerberos realm `LAB.TEST` and OpenLDAP directory `dc=lab,dc=test` |
| `nfs-server.lab.test` | `192.168.56.30` | LDAP identity lookup, NFS exports, and group-based access control |
| `client.lab.test` | `192.168.56.40` | Linux console login through PAM and SSSD, plus the NFS mounts |

All three VMs share an isolated lab network. A separate NAT connection provides package access. They use stable hostnames and synchronized clocks.

## Setup guides

| Component | Guide | Contents |
| --- | --- | --- |
| MIT Kerberos | [Kerberos deployment](https://github.com/alesyacurtis/ubia-final-project/blob/main/kerberos-authentication/README.md) | KDC and client configuration, principals, password policy, keytab tests, and logging |
| OpenLDAP and Linux login | [LDAP and SSSD setup](https://github.com/alesyacurtis/ubia-final-project/blob/feature/ldap-unix-auth/ldap/README.md) | Directory entries, StartTLS, Linux identity lookup, and Kerberos-backed PAM |
| NFSv4.2 | [NFS deployment](https://github.com/alesyacurtis/ubia-final-project/blob/feature/nfs-server/secure-file-server/README.md) | Directory preparation, export profiles, mount checks, and baseline evidence |

1. Set up the Kerberos realm and verify ticket issuance. The original Kerberos scripts target Ubuntu 22.04 LTS. The LDAP guide records the Ubuntu 24.04 setup used in GNS3.
2. Load the LDAP accounts and groups. Verify StartTLS and use the NSS-only SSSD profile on the NFS server and the PAM profile on the client.
3. On the NFS server, provision a service keytab for `nfs/nfs-server.lab.test@LAB.TEST` and apply the protected export profile. Mount the exports from the client using the server's fully qualified hostname. Generate credentials, keytabs, and private certificate keys locally on the lab VMs.

## Verified results

- **Kerberos:** The KDC issued ticket-granting tickets (TGTs) and service tickets. We verified keytab authentication, lockout after five failed attempts, and recovery after an administrative unlock.
- **LDAP and Linux login:** The NFS server retrieved the three accounts through LDAP StartTLS and resolved their UID, GID, and group membership through SSSD. Each account received a TGT after signing in at the Linux client console.
- **NFS integration:** We verified `sec=krb5p` on all three server exports and client mounts. The `nfsuser` session acquired the NFS service ticket and all seven file-access checks matched the expected results.

| Account | Observed on the shared testbed |
| --- | --- |
| `nfsuser` | Wrote and read a file in `shared`. A write to `private` was denied. Read the demo file in `readonly`, where writing returned a read-only filesystem error. |
| `nfsadmin` | Wrote and read files in `shared` and `private`. Membership in both `nfs_users` and `nfs_admins` allowed access to both directories. |
| `nfsguest` | Received a TGT. Listing `shared` returned `Permission denied`. |

### Quick verification

On the **NFS server**, confirm the directory identities and active exports.

```bash
getent -s sss passwd nfsuser nfsadmin nfsguest
id nfsadmin
sudo exportfs -s
```

On the **client**, check the mounted security mode. Run `klist` in the `nfsuser` session after accessing `/mnt/nfs/shared` to see the NFS service ticket.

```bash
findmnt -rn -t nfs,nfs4 -O sec=krb5p -o TARGET,SOURCE
klist
```

### VirtualBox baseline

The separate `sec=sys` baseline used local accounts. It confirmed the directory permissions and demonstrated root squashing. Wireshark showed the test write payload in plaintext. Sequential `fio` runs averaged **34.37 MiB/s for writes** and **103.37 MiB/s for reads**. The packet capture and throughput figures apply to that VirtualBox baseline. The shared GNS3 tests verified the protected configuration and access behavior. [Baseline evidence](https://github.com/alesyacurtis/ubia-final-project/blob/feature/nfs-server/secure-file-server/tests/baseline.md) · [Benchmark method and data](https://github.com/alesyacurtis/ubia-final-project/tree/feature/nfs-server/secure-file-server/benchmarks)

## Team

| Student | Contribution |
| --- | --- |
| Gleb Petrov | MIT Kerberos realm, principal and password policy management, ticket and keytab tests, and logging |
| Alesia Shemiakina | OpenLDAP, StartTLS, SSSD and PAM, plus assembly and verification of the shared GNS3 testbed |
| Ilyas Abdulkayumov | NFSv4.2 exports and ACLs, root-squash tests, baseline packet capture and benchmarks, and the NFS deployment kit |

