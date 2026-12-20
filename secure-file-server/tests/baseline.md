# VirtualBox client evidence

The lab used two Ubuntu guests on a host-only network. The client at `192.168.56.40` mounted three NFSv4.2 exports from `192.168.56.30` over TCP with `sec=sys`. The [client mount and ID screenshot](evidence/mounts-and-ids.webp) records the mount options and local identities. The [server export status](exports-status.txt) confirms the client restriction and `root_squash`.

## Access tests

Each path below is relative to `/mnt/nfs/`. The [terminal screenshot](evidence/access.webp) shows the two new files, their owning groups and the four failed operations.

| Client identity | Attempted creation | Observed result |
|---|---|---|
| nfsuser | `shared/client-user.txt` | Created with group nfs_users |
| nfsadmin | `private/client-admin.txt` | Created with group nfs_admins |
| nfsuser | `private/denied.txt` | Permission denied |
| nfsguest | `shared/denied.txt` | Permission denied |
| nfsuser | `readonly/denied.txt` | Read-only file system |
| Client root | `shared/root-test.txt` | Permission denied |

The client also refused to list `shared` for `nfsguest`. The read-only test returned a filesystem error. Both the mount and the server export were read-only. The root denial is consistent with the export's root squashing and directory permissions.

## Plaintext write

The client captured NFS traffic on `enp0s8` with capture filter `host 192.168.56.30 and tcp port 2049`. Wireshark displayed one of the 39 captured packets for this display filter.

```text
tcp contains "KERBEROS_PROJECT_UNENCRYPTED_TEST_2026"
```

[Frame 14 in Wireshark](evidence/wireshark-write.webp) is a 314-byte client request to TCP port 2049. Its NFS WRITE operation has offset 0 and length 39 bytes. The marker occupies 38 bytes and is followed by a newline. The ASCII pane exposes the file contents to an observer of this transfer.

The original capture was stored on the lab client at `~/nfs-project/captures/nfs-unencrypted.pcap`. This repository contains the filtered screenshot. The protected comparison remains pending.

## Storage throughput

All six [fio summaries](evidence/fio-summary.webp) reported zero errors. The [benchmark notes](../benchmarks/README.md) give the observed spread, workload and repeat procedure. The [CSV](../benchmarks/sec-sys.csv) preserves the bandwidth and duration of every run.
