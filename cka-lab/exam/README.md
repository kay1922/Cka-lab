# CKA Sample Exam Environments

Provision the lab environments for Sander van Vugt's CKA **sample exams**
([github.com/sandervanvugt/cka](https://github.com/sandervanvugt/cka)) as
pre-built, running Kubernetes clusters — ready to solve exam tasks and grade
with the course's own `examN-grade.sh` scripts.

These scripts clone the existing `../../base-images/ubuntu-22.04-cka-k8s.qcow2`
image (k8s 1.34 binaries + control-plane images pre-pulled) onto an isolated
NAT network `cka-exam` (192.168.101.0/24). The base lab (`cka-lab` network,
`cka-*` VMs, web UI) is left completely untouched.

## Topologies

| Exam | Nodes | Names | Grader check |
|------|-------|-------|--------------|
| 1 | 5 | `control1` `control2` `control3` `worker1` `worker2` | 3 nodes named *control* + 5 Ready |
| 2 | 3 | `control` `worker1` `worker2` | 3 Ready |

| Node | IP | Node | IP |
|------|----|------|----|
| control1 | 192.168.101.11 | control  | 192.168.101.21 |
| control2 | 192.168.101.12 | worker1  | 192.168.101.22 |
| control3 | 192.168.101.13 | worker2  | 192.168.101.23 |
| worker1  | 192.168.101.14 | | |
| worker2  | 192.168.101.15 | | |

## Usage

```bash
cd cka-lab/exam

EXAM=2 bash provision-exam.sh    # 3-node cluster (~4 min)
EXAM=1 bash provision-exam.sh    # 5-node cluster (~5 min)

bash teardown-exam.sh            # remove exam VMs (keeps the network)
REMOVE_NET=1 bash teardown-exam.sh   # remove VMs + network + seeds
```

Provisioning is idempotent: it removes any existing VMs of the target exam
first, so you can re-run it to reset the environment. The two exams share the
`cka-exam` network but **cannot run at the same time** on this host (RAM).

## Running the sample exam + grader

The course repo is cloned to `~/cka` on every control node, and each control
node has a working kubeconfig.

```bash
ssh -i ../cka-lab-key ubuntu@192.168.101.11    # exam 1 → control1
ssh -i ../cka-lab-key ubuntu@192.168.101.21    # exam 2 → control

cd ~/cka
bash exam1-grade.sh     # (or exam2-grade.sh)
```

Task instructions for each exam are in `~/cka/labs/exam1-task*.sh` /
`exam2-task*.sh`, and the PDFs / text files in the repo.

## RAM notes (important on this ~8 GB host)

The host has ~7.8 GB RAM. Default sizing:

| | control(1) | control2/3 | worker1/2 | total |
|--|--|--|--|--|
| Exam 1 (default, **real HA**) | 1792 | 1792 (control planes) | 1024 | **7424 MB** |
| Exam 2 | 2048 | — | 2048 | **6144 MB** |

**Exam 1 builds a real stacked 3-control-plane HA cluster by default.**
`control1` runs `kubeadm init --control-plane-endpoint <control1-ip>:6443
--upload-certs`; `control2`/`control3` join as genuine control planes (their own
etcd + apiserver). This is faithful to an HA build but **over-commits** this
host's 7.8 GB (7424 MB committed). In practice it runs with ~5.7 GB resident and
leans on **host swap** for the rest (make sure the host has a swapfile — this one
has 4 GB). KSM is enabled best-effort but does not merge guest RAM on every host,
so don't count on it. Expect swapping under load and some etcd latency
sensitivity; it is fine for light task practice, not for heavy workloads. Tune
RAM with `E1_HA_CTRL_RAM`, `E1_WORKER_RAM`, etc. (see `topology.sh`). If it feels
unstable, use the lighter mode below.

### Lighter exam 1 (fits comfortably)

```bash
EXAM=1 EXAM1_HA=0 bash provision-exam.sh
```

`control2`/`control3` instead join as ordinary **workers** (2048/1024/1024… =
6144 MB). Still passes the grader — `labs/exam1-task1.sh` only checks for 3 nodes
*named* control and 5 nodes Ready, not that they are real control planes — but
you lose true HA/etcd-quorum behaviour.

## What provisioning does

1. Defines the isolated `cka-exam` NAT network (static DHCP reservations).
2. Generates cloud-init seeds (hostname + `/etc/hosts` + SSH keys) per node.
3. Clones the k8s image (CoW) and boots all nodes in parallel.
4. `kubeadm init` on the primary control node, applies Calico v3.32.
5. Joins the remaining nodes (as workers, or control planes under `EXAM1_HA=1`).
6. Distributes kubeconfig to all control nodes.
7. `git clone https://github.com/sandervanvugt/cka` to `~/cka` on control nodes.
8. Verifies all nodes reach Ready.

## Known limitations

- **Inter-node SSH is not pre-configured.** A few exam tasks (and their graders,
  e.g. exam 1 task 9) SSH *between* the VMs — control → worker — to check or change
  node-level services. That fails with `Host key verification failed` until you set
  up passwordless SSH between nodes yourself (as the course expects). The lab login
  key (`../cka-lab-key`) is authorized on every node; distributing its private key
  to the control node + `StrictHostKeyChecking=accept-new` would make those graders
  pass. Not done automatically yet.
- **`exam2-task2`** compares against the *absolute latest* upstream k8s (live GitHub)
  while the image pins 1.34 — that one "upgrade to latest" check can't fully pass.

## Files

| File | Purpose |
|------|---------|
| `topology.sh` | Sourced config: node names, IPs, MACs, RAM, join roles per `EXAM` |
| `provision-exam.sh` | Build the running cluster end to end |
| `teardown-exam.sh` | Remove exam VMs (and optionally the network) |
