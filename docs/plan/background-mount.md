# Background mounts

Goal: `mount -d` returns only after mounting, keeps the unprivileged NFS process alive after terminal close, and preserves the existing unmount/flush contract.

- `src/main.rs`: start a detached child, exchange readiness over pipes, and run `mount_nfs` from the foreground parent so sudo retains the terminal. The child publishes its state before acknowledging success and writes runtime output to a private log.
- `README*.md`: document the flag, log, and shutdown command.
- Verify the CLI flag and detached startup failure without sudo or an external service. For a live check, mount with an authorized S3 bucket, close the terminal, then unmount from another terminal and check the flush result.
- Do not fork a running Tokio runtime or return success on child startup failure. Rollback: normal unmount, then rerun in foreground without `-d`.

Verified: debug build, `mount --help`, and detached invalid-target failure with a mode-600 log. Live mounting and terminal-close behavior were not exercised.
