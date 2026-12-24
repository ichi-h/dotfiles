# pi → LiteLLM verification

Without decryption, from `k8s/` with Helm, jq and Node 24:

```sh
./releases/litellm/tests/config.sh
```

## Phase 1: live checks (opt-in; billed by OpenRouter)

Use a cluster that enforces NetworkPolicy. Apply the matching Helmfiles with SOPS
and use a pi image built from this revision (the publish workflow runs on main).
Check the rollout before sending prompts:

```sh
kubectl -n litellm rollout status deployment/llm-gateway
kubectl -n opensandbox get pods -L llm-access
```

Create a fresh pi sandbox with `metadata: {"llm-access":"enabled"}`. Only set
this for trusted jobs. This is an opt-in, **not** image attestation: callers who
control metadata can grant the same access to any image. Keep the provisioning
API trusted. The limits (4 concurrent requests and 60 starts per minute) are
shared per Pod, not a spend cap. Limit the key's credit on OpenRouter.

Inside that sandbox, in an empty directory, run:

```sh
url=http://llm-gateway.litellm.svc:8080
# Expect 404 and 400 respectively. Neither request should reach the provider.
curl -sS -o /dev/null -w '%{http_code}\n' -X POST "$url/key/generate"
curl -sS -o /dev/null -w '%{http_code}\n' "$url/v1/chat/completions" \
  -H 'Content-Type: application/json' -d '{"model":"other","messages":[]}'
# Expect SSE data frames ending in [DONE].
curl -fsSN --max-time 90 "$url/v1/chat/completions" -H 'Content-Type: application/json' \
  -d '{"model":"or-code","messages":[{"role":"user","content":"Say hello"}],"stream":true}'
# Verify actual tool events, child output and file contents, not just the final reply.
pi --no-session --mode json -p 'Write exactly phase-one to check.txt using write, read it back using read, then ask a synchronous scout subagent to independently read the same file and report the contents.' \
  | jq -c 'select(.type == "tool_execution_end") | {toolName,isError,result}'
test "$(cat check.txt)" = phase-one
```

Repeat the first curl with `--connect-timeout 5` from an **unlabelled** base
sandbox. It must not receive an HTTP response. Port 4000 is loopback-only in
the gateway Pod and is not exposed by the Service. The gateway does not forward
client headers. Only LiteLLM receives the OpenRouter Secret. Its master key is
ephemeral, shared with the gateway via a memory-backed volume, never with pi.

## Phase 2: ChatGPT subscription (optional, personal use only)

`or-code` stays the default. There is no automatic fallback. The pi image lists
`sandbox/chatgpt-code` even when the gateway rejects `/v1/responses` (404).
Enabling it grants **every** `llm-access=enabled` sandbox access to the same
account's Codex quota. Use only with trusted, single-user provisioning. Check
plan support for GPT-5.3 Codex, applicable terms and device-code sign-in before
opting in. This uses LiteLLM's `chatgpt/` provider, not an OpenAI API key.

LiteLLM 1.115.0 does not lock OAuth refreshes across threads. The gateway allows
one `/v1/responses` request per Pod at a time, through the end of the stream.
Overlapping requests get 429; `or-code` remains available within the shared
limits (4 concurrent, 60 starts per minute). If a client disconnects before
upstream headers arrive, the gateway holds the slot until headers, failure or
the five-minute upstream timeout so it doesn't interrupt a refresh.

### First login or reauthorization

Keep `litellm.enabled` true. From `k8s/` on a trusted admin terminal, with the
correct context and SOPS access, temporarily override `litellm.chatgpt.mode`.
Pause concurrent reconciles. Dev requires kind's `standard` StorageClass;
prod uses a dedicated Rook Ceph RBD class. Do not run this inside a sandbox.

```sh
env_name=dev  # or prod
release() { helmfile -e "$env_name" -f releases/litellm/helmfile.yaml.gotmpl "$@"; }
release --state-values-set litellm.chatgpt.mode=login sync
kubectl -n litellm rollout status deployment/llm-gateway
kubectl -n litellm wait --for=condition=Ready pod/litellm-chatgpt-login --timeout=180s
```

**Optional: force a fresh login.** After remote revocation or when switching
accounts, LiteLLM may reuse an unexpired token. Only after confirming the
login-mode rollout detached the PVC from the proxy, and **before** logging in,
run this in the login Pod to remove `auth.json`. **This discards any valid
session on disk.** Skip this step for normal login or reuse.

```sh
kubectl -n litellm exec litellm-chatgpt-login -- python -c \
  "import os, pathlib; (pathlib.Path(os.environ['CHATGPT_TOKEN_DIR']) / 'auth.json').unlink(missing_ok=True)"
```

Log in from the trusted admin terminal:

```sh
kubectl -n litellm exec -it litellm-chatgpt-login -- python -c '
import json, os, pathlib
os.umask(0o077)
from litellm.llms.chatgpt.authenticator import Authenticator
auth = Authenticator()
token = auth.get_access_token()
saved = json.loads(pathlib.Path(auth.auth_file).read_text())
if not token or saved.get("access_token") != token or not saved.get("refresh_token"):
    raise SystemExit("OAuth persistence failed")
print("Credentials persisted")'
```

Wait for the rollout **before** exec: ReadWriteOnce does not exclude two Pods
on the same node. Login mode keeps OpenRouter running but detaches the PVC from
the proxy. The one-off Pod sleeps for at most 30 minutes. The device URL and
code go to the exec session, not the container log. Follow them privately in
your browser; never paste codes or `auth.json` into chat or Git. A still-valid
login can be reused without prompting. If the Pod expires, delete it and repeat
login mode. On cancellation delete it and sync with mode `disabled`.

After success, remove the login Pod before giving the proxy write access. Set
`litellm.chatgpt.mode: enabled` (nested under `litellm.chatgpt`) in the selected
SOPS environment for subsequent syncs, **not** the OAuth data. Then run:

```sh
kubectl -n litellm delete pod litellm-chatgpt-login --wait=true
release sync
kubectl -n litellm rollout status deployment/llm-gateway
```

### Persistence and refresh

In a trusted labelled pi sandbox with the updated image, check streaming and an
actual `read` tool result in an empty directory:

```sh
printf 'phase-two\n' > check.txt
pi --no-session --model sandbox/chatgpt-code --mode json -p 'Use read on check.txt and report its contents.' \
  | jq -c 'select(.type == "tool_execution_end" or .type == "message_end")'
```

From the admin terminal record only the expiry and file modification time:

```sh
expiry() {
  kubectl -n litellm exec deployment/llm-gateway -c litellm -- python -c '
import json, os, pathlib
p = pathlib.Path(os.environ["CHATGPT_TOKEN_DIR"]) / "auth.json"
print(json.loads(p.read_text())["expires_at"], p.stat().st_mtime)'
}
expiry
kubectl -n litellm rollout restart deployment/llm-gateway
kubectl -n litellm rollout status deployment/llm-gateway
expiry
```

Repeat the pi request without logging in, then again after the original expiry.
Check `expiry` advances and requests still work after another restart. Do not
edit live tokens to force expiry. If refresh fails, repeat login mode. Setting
mode to `disabled` and syncing closes the route and unmounts the credential;
the PVC is retained. Disabling is not revocation: revoke access separately and
securely dispose of retained storage and any backups when retiring it.
