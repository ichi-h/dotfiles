# Phase 1 verification

Without decryption, from `k8s/` with Helm, jq and Node 24:

```sh
./releases/litellm/tests/config.sh
```

## Live checks (opt-in; billed by OpenRouter)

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
