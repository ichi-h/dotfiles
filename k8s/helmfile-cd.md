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

## Discord notifications

Set `DISCORD_WEBHOOK_URL` in `nix/.envrc` and rebuild yomogi with the documented
impure NixOS command. The example file keeps an empty placeholder; do not commit
the actual URL. An empty or unset value disables notifications without changing the
apply diff gate, success record, or retry behavior.

When configured, apply mode first runs `diff --detailed-exitcode`. Only exit
status 2 triggers an apply-start notification, the apply itself, and a success or
failure notification. No diff means no apply or notification, and a diff error
never starts an apply. All three notifications mention `@everyone` and include
a summary of the pre-apply diff, not a report of completed changes. Failure
notifications also include captured apply stdout/stderr.
Notification delivery failures never change the apply result, success record, or
retry behavior. Curl uses a 3-second connection timeout and a 10-second total
timeout; internal environment overrides keep timeout tests short. The success
record is committed before the success notification is attempted. Notification
payloads use stdin rather than curl arguments, and the URL is read from a private
temporary curl config removed with the working directory. The exported webhook
variable is unset before Helmfile starts so templates and hooks do not inherit it.

The Node.js formatter lists affected releases and resource headers from the
full diff (`+` added, `~` changed, `-` removed). Parentheses show recognized
field names from changed lines, not values or full YAML paths. Unknown formats
show a notice instead of raw diff text. To fit Discord's 2000 UTF-16 units,
the formatter counts omitted rows and reserves space for the first and last
150 code points of long apply errors.

Resource names can be sensitive and apply errors can contain plaintext secrets,
including values from non-Secret manifests. Use a private Discord channel and
protect the webhook URL. The URL is read during impure evaluation into the
service environment; the timer still does not read the local `.envrc` at
runtime. This required impurelibs-to-systemd path also leaves the value in the
generated unit in `/nix/store`. Anyone able to read that unit can recover the
credential, so include the generated unit and Nix store in the webhook's trust
boundary.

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
