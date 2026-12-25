# Helmfile CD on yomogi

The `helmfile-cd.timer` unit starts five minutes after boot and polls again five
minutes after each run. It trusts **protected `main` as root**, even in `diff`
mode: the flake, Helmfile templates and hooks can execute code. Keep changes to
`k8s/` reviewed. The timer never runs the node-label bootstrap script.

## First run

The service reuses the existing `~/dotfiles/k8s/key.txt` in the configured
user's home on yomogi. Keep the file private (mode `0600`) and its parent
directories trusted: systemd reads the path as root at each service start.
Only the path goes into the NixOS configuration. Rotate the key in place;
no separate copy or `AGE_KEY` export is needed.

1. Rebuild yomogi as usual with `services.helmfile-cd.mode = "diff"`. The unit
   uses `/etc/kubernetes/cluster-admin.kubeconfig`, a private HOME, and a fresh
   snapshot of `main:k8s` with its own `use flake` envrc. It does not read your
   local `.envrc` or shell exports. Mirror any extra non-secret overrides (e.g.
   `AWS_REGION`) in the unit environment before comparing results.

   ```sh
   sudo systemctl start helmfile-cd.service
   sudo journalctl -u helmfile-cd.service -n 30
   ```

2. Confirm the commit and diff result. Rendered output and errors can contain
   secrets, so the journal only gets a status for the direnv command. Inspect
   the full diff privately at the same revision with `sudo direnv exec . helmfile
   -e prod diff`. Change the mode in `nix/hosts/yomogi/configuration.nix` to
   `"apply"` and rebuild only when ready. This applies the **latest main**, not
   necessarily the revision you checked. Returning to `diff` stops future
   applies; it does not roll back deployed resources.

## Operation

Only a change of mode or `k8s/` tree triggers work after success. Failed runs
retry on the next tick; live drift alone does not. To force a retry, stop the
timer, wait for any active service to finish, remove
`/var/lib/helmfile-cd/last-success`, then start the timer again. For rollback,
revert the change on `main` and review the resulting diff.

For manual production changes on yomogi, share the lock (a plain `direnv exec`
does not take it). The timer will skip a busy tick. Manual changes do not update
the success record.

```sh
sudo flock /var/lib/helmfile-cd/deploy.lock direnv exec . helmfile -e prod apply
```
