---
name: berkelium
description: Use when working with Berkelium (berkelium.scs.lbl.gov, *.bk.lbl.gov), the LBNL Science IT Kubernetes cluster - writing or validating manifests, running GPU pods, jobs, services or vLLM endpoints there, kubectl or kubelogin errors such as unknown command "oidc-login", namespaces, CephFS volumes, Harbor images, HTTPRoute ingress, Coder workspaces (coder.bk.lbl.gov), the Catalyst LLM gateway, or deciding whether work belongs on Berkelium or Lawrencium. For SLURM jobs on Lawrencium use `lrc-cluster`; for free nodes and GPUs there `lrc-nodes`.
license: MIT
compatibility: Needs an LBNL SSO identity and a Berkelium namespace for cluster access; curl and jq for bk-mcp; kubectl with kubelogin (kubectl-oidc_login).
---

# Berkelium

Berkelium is the LBNL Science IT Kubernetes cluster (pilot since November 2026): GPU pods, batch jobs, long-running services, Coder workspaces and model serving. It complements Lawrencium; it does not replace it. Docs: https://berkelium.scs.lbl.gov/docs.

The command `bk-mcp` (`scripts/bk.sh`, on PATH after the skills' `install.sh`) talks to the Berkelium MCP server; `-h` prints its usage.

| Command | Does |
|---|---|
| `bk-mcp rules` | current admission rules, GPU fleet and storage classes |
| `bk-mcp validate FILE` | checks a (multi-document) manifest against those rules |
| `bk-mcp ping` | checks that the MCP server answers |

The same server is an MCP endpoint (`https://berkelium.scs.lbl.gov/mcp`, streamable HTTP, no authentication) with the tools `get_cluster_rules_and_specs` and `validate_manifest`; register it in your agent when you work there often (`claude mcp add --scope user --transport http berkelium URL`, `codex mcp add berkelium --url URL`, `opencode mcp add --global berkelium --url URL`).

## Before submitting anything

1. Read the live rules (`bk-mcp rules` or the MCP tool). The docs and the validator disagree in places (storage classes, registry host). The validator is a linter without cluster access: follow it, and confirm against the cluster (`kubectl get storageclass`) when in doubt.
2. Validate every manifest (`bk-mcp validate FILE` or `validate_manifest`) and fix every violation before `kubectl apply`.
3. Rules enforced today: CPU and memory `requests` and `limits` on every container; no `sleep infinity`, `tail -f /dev/null` or idle loops; PVCs use `storageClassName: cephfs`; node NVMe scratch is `emptyDir` only.

## Targeting the right cluster

Keep the portal kubeconfig as `~/.kube/berkelium.yaml`, separate from other clusters (see [references/access.md](references/access.md)). Pass `--kubeconfig ~/.kube/berkelium.yaml` (or an explicit `--context`) and `-n <namespace>` on every kubectl command; never rely on whatever context is current.

## Policies that kill workloads

- Bare `kind: Pod` objects count as interactive and are deleted after 6 hours; use a Job or Deployment for anything longer.
- Idle pods holding GPUs are terminated. Delete GPU workloads as soon as the work ends.
- Without explicit resources the namespace LimitRange applies (1 CPU, 1Gi), which throttles or OOM-kills real work.

## Agent autonomy

Unless the user's personal skill says otherwise: read-only commands (`get`, `describe`, `logs`, `top`, `auth can-i`, `bk-mcp`) need no approval; `apply`, `delete`, `scale` and anything that requests GPUs need the user's confirmation, in the user's own namespace only. Never touch another namespace or a cluster-scoped object, and never print kubeconfig contents or tokens.

## Where to look

| Need | Read |
|---|---|
| Access, kubeconfig, kubelogin errors, headless or SSH login, Coder, Catalyst, support | [references/access.md](references/access.md) |
| GPU requests (extended resources, DRA, MIG), storage, data transfer, images, ingress, Ray, SLURM-to-Kubernetes mapping | [references/workloads.md](references/workloads.md) |

## Berkelium or Lawrencium

Use Berkelium for GPU work that fits in containers (training, inference, vLLM serving), services that must stay up, web UIs, Ray, and workflows that need Kubernetes. Keep MPI simulations (LAMMPS and similar), established SLURM campaigns and anything that needs Lawrencium filesystems on Lawrencium: the Berkelium docs describe no way to mount `/global/scratch` or `/global/home`, so data moves through S3 (`ceph.lbl.gov`), rsync or scp from inside a pod.
