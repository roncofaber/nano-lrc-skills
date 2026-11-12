# Berkelium access, auth and services

Sources: https://berkelium.scs.lbl.gov/docs/start/getting-access/, /docs/start/using-berkelium, /docs/workloads/coder, /docs/catalyst/client-configs (read 2026-11-12). The portal pages (`/portal/*`) need LBNL SSO.

## Getting access

1. Open to LBNL staff, postdocs and affiliated guests with an LBNL SSO identity. External collaborators are added to a namespace by its PI.
2. Sign in at https://berkelium.scs.lbl.gov (Authentik, LBNL SSO).
3. Portal > Create Namespace: name (RFC 1123, 2 to 63 lowercase alphanumerics and hyphens, no `kube-`, `berkelium-` or other reserved prefixes, no `-system`/`-operator` suffix), project title, division, PI, PI email, grant or justification. Provisioning is immediate; members get the `edit` role in the namespace.
4. Portal > CLI & Kubeconfig: pick the namespace and download the file.
5. Save it as `~/.kube/berkelium.yaml` (`chmod 600`) rather than over `~/.kube/config`, which may hold other clusters. To see every context in one place, `export KUBECONFIG="$HOME/.kube/config:$HOME/.kube/berkelium.yaml"`; the current context still comes from the first file. Check with `kubectl --kubeconfig ~/.kube/berkelium.yaml get pods -n <ns>`.

Headless automation (CI, instruments) gets a scoped service-account token through a Science IT ticket, not a personal kubeconfig.

## kubelogin (OIDC)

The kubeconfig runs `kubectl oidc-login get-token` (int128/kubelogin, installed on `PATH` as `kubectl-oidc_login`: `brew install int128/kubelogin/kubelogin`, `kubectl krew install oidc-login`, or the release binary from https://github.com/int128/kubelogin/releases). Issuer `https://authentik.scs.lbl.gov/application/o/berkelium-k8s/`. Tokens are cached and refresh on their own; the lifetime is not documented.

| Symptom | Fix (edit the `args` of the `users[].user.exec` block) |
|---|---|
| `unknown command "oidc-login"` | kubelogin is not installed or not on `PATH` |
| Remote SSH session or Lawrencium login node, no browser | add `--grant-type=device-code` and `--skip-open-browser`, then open the printed `https://authentik.scs.lbl.gov/device?user_code=...` URL locally |
| Port 8000 already in use | `--listen-address=127.0.0.1:18000` |
| DBus or keyring errors | `--token-cache-storage=disk` |
| WSL cannot open a browser | `--browser-command=<path to Windows browser>` |
| Forbidden after a group or namespace change | `kubectl oidc-login clean`, then retry |

The API server URL and context names come from the downloaded file; do not guess them.

## Coder workspaces

https://coder.bk.lbl.gov (Coder v2.35, LBNL SSO). CLI: `coder login https://coder.bk.lbl.gov`, `coder ssh <workspace>`, or `coder config-ssh` then `ssh coder.<workspace>`. Workspaces run in the shared `coder` namespace with 1 to 64 cores, up to 256 GiB RAM and 0 to 8 GPUs; only `/home/coder` persists. Templates include `ai-agents` (Claude Code, opencode, Codex CLI, Gemini CLI, Aider, pre-wired to CBorg), `vllm` (OpenAI-compatible server on port 8000), `cuda`, `data-lab` and `ollama-webui`; each auto-stops after a template TTL (4 h for GPU templates such as `cuda` and `vllm`, 48 h for `ai-agents`). A dotfiles repository URL can be set per workspace; Coder clones it and runs its `install.sh` (or links its dotfiles).

## Catalyst LLM gateway

A second LBL gateway run on Berkelium: OpenAI-compatible `https://catalyst.bk.lbl.gov/v1`, Anthropic-compatible `https://catalyst.bk.lbl.gov/anthropic`. Tokens (`bk-...`, shown once) come from Portal > Catalyst LLM API Tokens. The docs list one model, `gemma4`. CBorg stays the default gateway; use Catalyst only when the user asks.

## Support

Ticket: https://lbl.freshservice.com/a/catalog/request-items/214 or scienceithelp@lbl.gov. Office hours Wednesdays 10:30 to 12:00 PT (https://go.lbl.gov/scienceit-ofhr). Include the namespace, the resource name, a minimal manifest, and `kubectl describe` plus `kubectl logs --previous` output.
