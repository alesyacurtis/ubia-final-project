# NFSv4.2 throughput with `sec=sys`

On the VirtualBox client, three sequential write–read pairs averaged **34.37 MiB/s for writes** and **103.37 MiB/s for reads**. All six fio jobs reported `err=0`.

| Run | Write (MiB/s) | Write (s) | Read (MiB/s) | Read (s) |
|:----|--------------:|----------:|-------------:|---------:|
| 1 | 24.3 | 21.109 | 89.7 | 5.705 |
| 2 | 46.1 | 11.109 | 166 | 3.086 |
| 3 | 32.7 | 15.660 | 54.4 | 9.418 |
| Mean | **34.37** | 15.959 | **103.37** | 6.070 |

[sec-sys.csv](sec-sys.csv) records the bandwidth, elapsed milliseconds and error codes shown in the client’s fio output. The [original screenshot](../tests/evidence/fio-summary.webp) shows all six summaries. The source filenames refer to logs under `~/nfs-project/benchmarks/` on that client. Each mean gives equal weight to the three reported values for that operation.

## Workload

The client `192.168.56.40` mounted `192.168.56.30:/srv/nfs/shared` at `/mnt/nfs/shared`. As `nfsuser`, fio 3.36 wrote 512 MiB to `benchmark-test.bin` and then read the same file. Each job used a single synchronous worker, queue depth 1 and 1 MiB blocks. Writes included a final fsync. Direct I/O bypassed the client page cache, but the server could still cache the data.

## Reproduce on the baseline client

Confirm the mount source, `vers=4.2`, `sec=sys` and write access with `findmnt -M /mnt/nfs/shared -o SOURCE,TARGET,OPTIONS`. Reserve at least 512 MiB of free space. Run this Bash block only on the test client. It creates a private directory on the share so that the repeated writes reuse only the new test file. It leaves that directory and the local logs in place for review.

```bash
(
    set -euo pipefail
    share=/mnt/nfs/shared
    source=$(findmnt -rn -M "$share" -t nfs,nfs4 -O sec=sys,vers=4.2,rw -o SOURCE)
    case "$source" in
        192.168.56.30:/srv/nfs/shared|nfs-server:/srv/nfs/shared|nfs-server.lab.test:/srv/nfs/shared) ;;
        *) echo "Unexpected NFS source $source" >&2; exit 1 ;;
    esac
    logs=$(mktemp -d "$HOME/fio-sec-sys.XXXXXXXX")
    work=$(sudo -u nfsuser mktemp -d "$share/fio.XXXXXXXX")
    printf 'Test directory %s\nLocal logs %s\n' "$work" "$logs"
    opts=(--filename="$work/benchmark-test.bin" --size=512M --bs=1M
          --ioengine=sync --direct=1 --numjobs=1 --group_reporting)
    for suffix in '' -2 -3; do
        sudo -u nfsuser fio --name=nfs_write "${opts[@]}" --rw=write --end_fsync=1 \
            | tee "$logs/write-sec-sys$suffix.txt"
        sudo -u nfsuser fio --name=nfs_read "${opts[@]}" --rw=read \
            | tee "$logs/read-sec-sys$suffix.txt"
    done
)
```

## Limits of the comparison

Read throughput varied by a factor of 3.05 between the slowest and fastest runs. With only three runs per operation, the mean is sensitive to this spread. To measure the cost of `krb5p`, repeat both profiles on the same lab machines with the same workload and comparable cache conditions. These VirtualBox measurements alone cannot establish encryption overhead.
