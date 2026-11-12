# Berkelium workloads

Sources: https://berkelium.scs.lbl.gov/docs (workloads, storage, networking, tutorials) and the MCP `get_cluster_rules_and_specs` output (read 2026-11-12). The fleet and rules change: `bk.sh rules` (this skill's `scripts/`) is authoritative.

## SLURM to Kubernetes

| SLURM | Berkelium |
|---|---|
| `sbatch job.sh` | `kubectl apply -f job.yaml` (a `batch/v1` Job) |
| job array | Indexed Job (`completionMode: Indexed`, `$JOB_COMPLETION_INDEX`) |
| `squeue` | `kubectl get jobs,pods -n <ns>` |
| `scancel` | `kubectl delete job <name> -n <ns>` |
| `--gpus` | GPU extended resource or DRA claim (below) |
| `--mem`, `--cpus-per-task` | `resources.requests` and `limits` |
| `/global/scratch` | a `cephfs` PVC (persistent) or `emptyDir` (node NVMe, lost when the pod ends) |
| interactive `srun --pty` | `kubectl run -it` (deleted after 6 h) or a Coder workspace |

## GPUs

Two ways to request them; nodeSelectors, tolerations and runtimeClass are not used.

- Extended resources: set the same count in `requests` and `limits`, for example `nvidia.com/h100: "1"`. Names: `nvidia.com/b300`, `nvidia.com/h200`, `nvidia.com/h100`, `nvidia.com/a100`, `nvidia.com/a40`, `nvidia.com/gpu` (an A40), `amd.com/gpu` (MI100, ROCm).
- DRA (recommended for multi-GPU and MIG): a `resource.k8s.io/v1` `ResourceClaimTemplate` with `deviceClassName` `nvidia-b300`, `nvidia-h200`, `nvidia-h100`, `nvidia-a100`, `nvidia-a40`, `gpu.nvidia.com`, `mig.nvidia.com` or `gpu.amd.com`, referenced from `pod.spec.resourceClaims` and the container's `resources.claims`. MIG slices (for example `1g.10gb` on H100/A100) are selected with a CEL expression on `device.attributes["gpu.nvidia.com"].profile`.

The docs list B300 and H200 nodes; the public inventory at https://berkelium.scs.lbl.gov/cluster showed only H100, A100, A40 and MI100 on 2026-11-12, often fully used. Check it before choosing a GPU type.

PyTorch data loaders need shared memory: mount an `emptyDir` with `medium: Memory` (for example `sizeLimit: 32Gi`) at `/dev/shm`, or workers die with a bus error.

## Storage and data

- Persistent: PVC with `storageClassName: cephfs`, `ReadWriteMany`. Sizes can grow online but never shrink. Kept for the life of the project; no backup policy is documented.
- Scratch: `emptyDir` (optionally `sizeLimit`) on node NVMe, lost when the pod ends.
- Moving data: S3 at `ceph.lbl.gov` (rclone, aws-cli, s5cmd), or rsync/scp from inside a pod with an SSH key from a Secret. Avoid `kubectl cp` beyond a few MB. The docs describe no Lawrencium filesystem mounts.

## Images

Public registries (docker.io, ghcr.io, nvcr.io, quay.io) pull directly. Private images go to Harbor: `docker login harbor.bk.lbl.gov` (LBNL SSO), push `harbor.bk.lbl.gov/<project>/<image>:<tag>`. Some doc examples use `registry.berkelium.scs.lbl.gov`, which does not resolve; use `harbor.bk.lbl.gov`. Pull secrets for private Harbor projects are not documented; ask Science IT.

## Networking

- Pods are IPv6-first (NAT64 for IPv4-only hosts): use hostnames, not IPv4 literals, and bind servers to `::`. GitHub, PyPI and Hugging Face need no proxy.
- Ingress is Gateway API: an `HTTPRoute` in your namespace with `parentRefs` to Gateway `ingress` in namespace `gateway` (`sectionName: https`), hostname `<name>.bk.lbl.gov`. Hostnames are LBL-internal by default; public exposure needs a CNAME request and Science IT.
- `type: LoadBalancer` Services are not supported yet. For a quick look use `kubectl port-forward`.

## Frameworks

Documented: Jobs and Indexed Jobs, KubeRay (`RayCluster`, `RayJob`, `RayService`; set `ipFamilyPolicy: PreferDualStack`), KubeVirt VMs, vLLM and Ollama through Coder templates. Not documented: Kubeflow or the Training Operator (PyTorchJob), the MPI Operator, Kueue, Argo. Multi-node PyTorch goes through Ray Train.
