# mount-sso

English | [简体中文](README.zh-CN.md)

Mount S3-compatible object storage as an ordinary directory on macOS.

The tool serves the bucket over a loopback NFSv3 listener and asks `mount_nfs` to mount it,
so `ls`, `cat`, `grep`, editors, `git` and build tools work without a FUSE extension, a
kernel module or an entitlement. Only the loopback interface is used; nothing is exposed
to the network.

### Quick start

Use `-d` so you can work in the same terminal and close it without stopping the mount.
Enter your sudo password if prompted. Once the command prints the PID and log path,
the mount is ready.

```console
$ mount-sso mount -d ~/mnt/bucket s3://my-bucket/reports \
    --endpoint http://127.0.0.1:9000 \
    --access-key-id minio --secret-access-key minio-secret

mounted /Users/me/mnt/bucket in background (PID 12345); log: /Users/me/Library/Caches/mount-sso/mount-12344-1795969571218353000.log

$ ls ~/mnt/bucket
q3.pdf  summary.csv
$ head -1 ~/mnt/bucket/summary.csv        # downloaded once, then served locally
region,revenue
$ echo draft > ~/mnt/bucket/notes.txt     # staged, uploaded after --flush-ms
$ mount-sso umount ~/mnt/bucket
```

`mount-sso umount` waits for pending uploads and reports the result. Omit `-d` to
keep the process and its logs in the foreground for troubleshooting.

## Why NFSv3 instead of FUSE

macOS ships an NFSv3 client that requires no kext, no entitlement and no `macFUSE`
installation; `/sbin/mount_nfs` exists on every current system. Serving NFSv3 on
`127.0.0.1` therefore gives a mountable filesystem with zero third-party dependencies —
the only privileged step is the `mount_nfs` call itself, which the tool wraps in `sudo`.

## Requirements

- macOS (uses `/sbin/mount_nfs` and `/sbin/umount`).
- Root for the mount step. The tool tries `sudo -n` first and falls back to an interactive
  `sudo`, so it works both in scripts and in a terminal.
- An S3-compatible endpoint: AWS S3, MinIO, Ceph RGW, Cloudflare R2, Alibaba OSS, ...

## Install

Paste this block into your terminal to install the latest stable release to `~/.local/bin` without sudo. It selects the macOS archive for your architecture and checks its SHA-256 before replacing an existing binary. The current `v0.1.3` release only has an Apple Silicon archive; Intel requires a release built by the new workflow or a source build.

```sh
(
  set -eu
  case "$(uname -m)" in
    arm64) arch=aarch64 ;;
    x86_64) arch=x86_64 ;;
    *) echo 'Unsupported Mac architecture' >&2; exit 1 ;;
  esac
  repo=https://github.com/yunhai-dev/mount-sso
  url=$(curl -fsSL -o /dev/null -w '%{url_effective}' "$repo/releases/latest")
  tag=${url##*/}
  case "$url" in
    "$repo"/releases/tag/v*) ;;
    *) echo 'Could not resolve the latest release' >&2; exit 1 ;;
  esac
  name="mount-sso-${tag#v}-$arch-apple-darwin"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  cd "$tmp"
  base="$repo/releases/download/$tag"
  curl -fsSLO "$base/$name.tar.gz"
  curl -fsSLO "$base/SHA256SUMS"
  awk -v file="$name.tar.gz" '$2 == file { print; found=1 } END { exit !found }' SHA256SUMS > checksum
  shasum -a 256 -c checksum
  tar -xzf "$name.tar.gz" "$name/mount-sso"
  mkdir -p "$HOME/.local/bin"
  install -m 755 "$name/mount-sso" "$HOME/.local/bin/mount-sso"
  "$HOME/.local/bin/mount-sso" --version
)
```

If `mount-sso` is not found afterwards, add `export PATH="$HOME/.local/bin:$PATH"` to `~/.zshrc` and open a new terminal.

From source:

```console
$ cargo install --path .
$ ./scripts/package-macos.sh    # tarball, zip and SHA256SUMS in dist/
```

By default `./scripts/package-macos.sh` builds only the host target (pass `TARGET=x86_64-apple-darwin` to cross-compile); for a universal binary install both targets
(`rustup target add x86_64-apple-darwin`) and merge with
`lipo -create -output mount-sso target/{aarch64,x86_64}-apple-darwin/release/mount-sso`.

## Usage

```
mount-sso mount <MOUNT_POINT> <TARGET> [OPTIONS]
mount-sso umount <MOUNT_POINT>
```

`<TARGET>` is `bucket` or `s3://bucket/prefix`. The mount point is created when missing.
The daemon runs in the foreground until the client unmounts (Finder "Eject", `umount`, or
`mount-sso umount`) or until it receives `SIGINT`/`SIGTERM`/`SIGHUP`; pending writes are
uploaded before the mount goes away.

Use `mount-sso mount -d <MOUNT_POINT> <TARGET>` to keep the mount running after closing
the terminal. Any sudo prompt stays in the foreground. The command returns after the
mount is ready and prints the daemon PID and log path. Stop it with
`mount-sso umount <MOUNT_POINT>` to see the final upload result.

`--prefix` is equivalent to a prefix in the target — `s3://bucket/reports` and
`s3://bucket --prefix reports` expose the same tree, and conflicting values are rejected.

### Credentials

Explicit flags win over the environment, which in turn wins over the usual AWS chain
(`AWS_PROFILE`, `~/.aws/config`, instance/task roles):

| Flag | Environment |
| --- | --- |
| `--access-key-id` | `AWS_ACCESS_KEY_ID` |
| `--secret-access-key` | `AWS_SECRET_ACCESS_KEY` |
| `--session-token` | `AWS_SESSION_TOKEN` |

Custom endpoints are addressed path-style and may use plain HTTP when the URL starts with
`http://` or when `--allow-http` is given. Without `--endpoint` the standard AWS endpoint
for the region is used.

## Options

| Option | Default | Meaning |
| --- | --- | --- |
| `--endpoint <URL>` | AWS | S3-compatible endpoint |
| `--region <REGION>` | env, then `us-east-1` | SigV4 signing region |
| `--prefix <PREFIX>` | – | Key prefix exposed as the mount root |
| `--allow-http` | off | Permit plain HTTP for AWS endpoints |
| `--read-only` | off | Mount read-only; every mutation returns `EROFS` |
| `-d`, `--daemon` | off | Run in the background after mounting |
| `--port <PORT>` | `0` (free port) | Loopback NFS port |
| `--dir-cache-ms <MS>` | `2000` | Background directory refresh interval (minimum 100 ms); also sets the kernel attribute cache in whole seconds (minimum 1 s) |
| `--flush-ms <MS>` | `1000` | Idle time after a write before the file is uploaded (minimum 50 ms) |
| `--cache-dir <DIR>` | fresh temp dir | Root for staged files and cached object contents; removed on exit unless given explicitly |
| `--max-stage-mib <MIB>` | `4096` | Cap on staged (written but not yet uploaded) bytes on local disk |
| `--read-cache-ms <MS>` | `30000` | How long a fetched object is served from the local copy; `0` disables the read cache |
| `--read-cache-mib <MIB>` | `4096` | Cap on cached object bytes; `0` disables the read cache |
| `--prefetch-mib <MIB>` | `256` | Objects up to this size are fetched whole on first read; `0` streams instead |
| `--keep-macos-junk` | off | Expose macOS bookkeeping files and upload AppleDoubles instead of hiding them |
| `-v`, `-vv` | – | Debug / trace logging to stderr; `MOUNT_SSO_LOG` overrides the filter |

## How the bucket becomes a file tree

- **Keys are paths.** `reports/2024/q3.pdf` below the mount root is `2024/q3.pdf` in the
  mounted tree.
- **Directories are inferred.** A `common_prefixes` entry from `ListObjectsV2` with
  delimiter `/` is a directory; no `dir/` marker objects are written. A directory created
  with `mkdir` exists in memory until a key lands below it, so it does not survive the
  mount (it disappears on unmount or process restart if it stayed empty).
- **Inodes are per session.** `fileid3`s are allocated per path on demand and cached
  together with listings; reading a stale inode returns `NFS3ERR_STALE`.
- **macOS metadata is excluded.** `.DS_Store`, `.Spotlight-V100`, `.Trashes`, `.fseventsd`,
  `.TemporaryItems`, `.DocumentRevisions-V100`, `.apdisk`, `.VolumeIcon.icns` and `Icon\r`
  are hidden from listings and lookups and refused on `create`/`mkdir` with `EACCES`
  (permission denied), even when the bucket already contains them.
- **AppleDouble files stay local.** `._name` siblings are macOS' way of storing extended
  attributes on filesystems without xattr support; `cp -a`, `ditto` and the Finder write one
  next to anything whose attributes they preserve. They are writable and readable for the
  duration of the mount, hidden from listings, and never uploaded — the bytes live in the
  staging file and evaporate on unmount. Refusing them instead would break attribute-
  preserving copies, so they are sunk rather than rejected. Moving a real file into that
  namespace (or out of it) is refused with `EACCES`. `--keep-macos-junk` disables the whole
  filter.
- **Attributes.** Files are `0644`, directories `0755`, both owned by the invoking user
  (the daemon runs unprivileged; only `mount_nfs` is elevated). Size and mtime come from
  the object; `chmod` and `utimes` are accepted and kept in memory for the session — S3 has
  nowhere to store them, so a remount returns to the defaults and to `last_modified`.
- **Unsupported operations.** No hard links, no symlinks (declared in `fsinfo` and
  rejected with `NFS3ERR_NOTSUPP`), no special files. `rename` is implemented as
  `CopyObject` + `DeleteObject` (or a per-key copy for directories), so it is not atomic
  and is not free on large objects.
- **Locking is client-side only** (`locallocks`): two hosts writing the same key are last
  writer wins, and locks are not shared between machines.

## Caching and write-back

Three layers keep a mounted tree from turning into one request per syscall:

| Layer | Behaviour | Tunables |
| --- | --- | --- |
| Metadata | First access lists the directory; subsequent lookups, listings and attribute reads use memory. A background task refreshes loaded directories and keeps the last successful listing on errors. Local changes update the cache immediately. | `--dir-cache-ms` |
| Read contents | The first read of an object up to the threshold downloads it whole and every later read is a local `pread` | `--prefetch-mib`, `--read-cache-mib`, `--read-cache-ms` |
| Write contents | Writes go to a staging file and are uploaded after an idle period, on unmount, or before an operation that must observe the bytes | `--flush-ms`, `--max-stage-mib` |

**Read cache.** Cached copies live in `<cache-dir>/read`, keyed by inode. A copy is used
only while the object's observed size/mtime still match and the entry is younger than
`--read-cache-ms`; it is dropped when the file is written (the staging file is
authoritative), when another client replaces the object, and after the TTL. Concurrent
reads of the same uncached object share a single download — the kernel typically keeps
sixteen 1 MiB reads in flight, and without that they would each start their own fetch.
Entries are evicted least-recently-used once `--read-cache-mib` is exceeded, leftover files
from an earlier process are removed at startup, and objects larger than `--prefetch-mib`
stream ranged GETs instead of being copied, so `tail` on a 10 GiB object does not pull
10 GiB.

**Write-back.** `write`, `truncate` and `create` operate on a staging file that starts as a
copy of the current object. The upload happens once the file has been untouched for
`--flush-ms` (so a burst of appends costs one PUT), plus on unmount and before `rename`.
Uploads up to 8 MiB are a single `PutObject`; larger files use multipart upload with 8 MiB
parts and up to 8 parts in flight. `create` publishes an empty object immediately so the
file is visible to other clients; the content follows with the flush.

## When the mount is torn down

`SIGINT`/`SIGTERM`/`SIGHUP`, `mount-sso umount` and a Finder eject all end the same way:
every staged file is uploaded, the outcome is reported, and only then does the daemon exit.

| Teardown | Order | What you see |
| --- | --- | --- |
| Ctrl-C / `SIGTERM` on the daemon | flush → report → unmount → exit | `sync complete: 3 files uploaded` (exit 0), or `sync incomplete: 1 file(s) not uploaded` with the reason (exit 1) |
| `mount-sso umount <DIR>` | unmount → wait for the daemon → report its result | the same lines; the exit code mirrors the flush |
| Finder eject, plain `umount` | unmount → the daemon flushes on its own and prints the result on its terminal | run `mount-sso umount <DIR>` afterwards to read the recorded outcome |

The daemon writes `pid`, mount point and flush outcome to
`~/Library/Caches/mount-sso/<hash>.state`, which is how `umount` — a separate process —
knows to wait (up to ten minutes) and can then tell you whether the sync finished.

Guaranteed: everything written before the teardown is either uploaded or reported as a
failure with a non-zero exit code; a failed upload is never silent.

Not guaranteed: `SIGKILL`, a crash or a power cut skip the flush. Writes staged inside the
last `--flush-ms` are lost, and `umount` then reports `the daemon exited without reporting a
flush result`. Lower `--flush-ms` to shrink that window.

To check independently, compare the bucket listing with the tree (`mc ls -r`, `aws s3 ls`)
or write a sentinel, unmount, and `cat` it back after remounting.

## Request cost

Measured with `mc admin trace` against MinIO (`rsize/wsize` = 1 MiB, `--dir-cache-ms 2000`,
default read cache) while driving the mounted tree:

| Operation | Requests to S3 |
| --- | --- |
| `ls` (21 entries), first | 1 × `ListObjectsV2` |
| `ls` again inside `--dir-cache-ms` | 0 |
| `stat` a file twice | 0 (attributes cached for `--dir-cache-ms`) |
| `md5` an 8 MiB file, first time | 1 × `HEAD` + 1 × `GetObject` (whole file, cached) |
| `md5` the same file again | 0 |
| `cat` a 16-byte file, first time | 1 × `HEAD` + 1 × `GetObject` |
| `cat` the same file again | 0 |
| three appends to one new file | 2 × `PUT` (empty object on create, content once after idle) |
| object replaced by another client | detected by a background directory listing; reading changed content may require a new `GET` |
| file larger than `--prefetch-mib` | 1 × ranged `GET` per MiB, no caching |
| `mkdir` | 0 until a key lands inside |
| `rmdir` | listings only (emptiness check); a directory is never a stored object |
| `rm` a file | 1 × delete |
| `mv` a file | 1 × `CopyObject` + 1 × delete of the source (after flushing it) |

### Bulk copies

`cp` walks its arguments one at a time — that is the tool, not the mount: each file costs a
`LOOKUP`, a `CREATE` and a `WRITE`, and only `CREATE` blocks on the network (one
empty-object `PUT`). File contents are staged and uploaded in parallel after `--flush-ms`.
Local mutations update the cached listing in place instead of dropping it, so the lookups
and creates of a run stay off the network.

200 small files against a local MinIO, release build:

| How | Wall time | S3 requests |
| --- | --- | --- |
| `cp -R src/. dst/` | 2.1 s | 400 × `PUT` + 4 probes |
| `ls \| xargs -P8 -n 25 cp` | 1.0 s | 400 × `PUT` + 18 probes |

The two `PUT`s per file are the empty object that makes the name visible and the content
flush; parallelising the copy is the lever for bulk transfers.

One cost is inherent to the client rather than the server: every `open` is preceded by a
`LOOKUP`, which costs one probe when the name is not in a warm listing. AppleDouble
`._name` siblings that macOS writes next to files with extended attributes stay in the
local staging area, so they cost no request and no object.

## Limits and semantics

- **Not a POSIX filesystem.** There is no locking across hosts, no atomic rename, no
  symlinks, no hard links, and permissions/mtime do not persist.
- **External changes are eventual.** They become visible after a successful background refresh of the loaded directory; a slow or failed refresh leaves its last snapshot available.
- **Writes are debounced.** Killing the process with `SIGKILL` (or a power loss) loses
  writes that were not uploaded yet; `SIGINT`/`SIGTERM`/unmount flush first.
- **Local disk is required.** Staged writes are bounded by `--max-stage-mib`; uploaded
  staging files are evicted when that budget is exceeded, and a later write re-downloads
  the object. Versioned buckets accumulate old versions on every overwrite.
- **File size.** `fsinfo` advertises a 5 TiB maximum, but the uploader caps a single
  multipart chain at 10 000 parts of 8 MiB, i.e. 80 GiB per file.
- **Empty directories do not survive** a remount, since S3 has no way to represent them.

## Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `mounting requires root privileges` | No `sudo -n` and no terminal to prompt in; run it from an interactive shell or configure passwordless sudo for `/sbin/mount_nfs`. |
| `... is already mounted` | Unmount first: `mount-sso umount <dir>` (or `umount -f <dir>` after a crash). |
| `listing the bucket failed` | Wrong endpoint/region/bucket, or the credentials cannot list the prefix. |
| `Resource busy` on unmount | A process is still using the tree; `lsof +D <dir>`, then retry or `umount -f`. |
| Command hangs after a crash | Stale NFS mount: `umount -f <dir>`, then remount. |
| Too many requests | Raise `--dir-cache-ms`, `--read-cache-ms` and `--prefetch-mib`; prefer one large sequential read over many small random ones when the objects are huge. |
| Local disk fills up | Lower `--max-stage-mib` / `--read-cache-mib`, or point `--cache-dir` at a larger volume. |
| `touch .DS_Store` fails with EACCES | Expected: bookkeeping names are refused so metadata stays out of the bucket. |
| `cp -a` warns about attributes | Expected: NFSv3 has no xattrs, so macOS falls back to a local-only `._name` sibling; the copy still succeeds. |
| Junk already in the bucket | It is hidden by the filter; delete it through the bucket itself (S3 console, `mc`, `aws s3 rm`). |

## Architecture

| Module | Role |
| --- | --- |
| `src/main.rs` | CLI, credential/endpoint wiring, loopback listener, signal handling, unmount on exit |
| `src/backend.rs` | Builds the `object_store` S3 client (path-style addressing, HTTP opt-in, region/credential precedence) |
| `src/vfs.rs` | `NFSFileSystem` implementation: namespace, inodes, staging, debounced flush, uploads |
| `src/cache.rs` | On-disk read cache: fetch-once, validation, LRU eviction |
| `src/mount.rs` | macOS `mount_nfs` / `umount` plumbing, including the sudo escalation and mount options |

Mount options are `locallocks,vers=3,tcp,rsize=1048576,actimeo=<dir-cache-ms>,
port=<port>,mountport=<port>,hard` plus `wsize=1048576` or `rdonly`.

## Development

```console
$ cargo build
$ cargo test          # unit tests in src/, integration tests in tests/
$ cargo clippy --all-targets
```

| Test file | Covers |
| --- | --- |
| `tests/vfs.rs` | Namespace and attribute behaviour through the `NFSFileSystem` trait |
| `tests/wire.rs` | NFSv3 framing of a few operations over the loopback server |
| `tests/requests.rs` | Request accounting: one download per object, one listing per TTL, no probes when a directory is warm, write coalescing |

The `requests.rs` suite wraps the in-memory store in a counting decorator, so it pins the
network cost of each operation instead of merely asserting the output. For an end-to-end
check against a real bucket, run MinIO locally (`docker run -p 9100:9000 minio/minio server
/data`) and watch requests with `mc admin trace --verbose`. Integration tests run against
`object_store`'s in-memory backend; no credentials are needed.

## License

MIT — see [LICENSE](LICENSE).
