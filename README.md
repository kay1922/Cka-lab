# CKA practice lab on kind

A self-hosted trainer for the Certified Kubernetes Administrator exam: a kubeadm cluster inside Docker (kind),
24 tasks covering every exam domain with automated checks, an exam-like terminal, staged hints and a timed
exam mode.

> Task statements, hints and `./lab` messages are currently in Russian.

## What's inside

| Component | Version / details |
|---|---|
| Cluster `kind-cka` | `cka-control-plane` (controlplane) + `cka-worker` (node01); kubeadm, static pods, kubelet under systemd, crictl |
| Kubernetes | v1.36.4 — one minor below the exam's v1.37, so the upgrade task has somewhere to go |
| CNI | Calico v3.33.1 (podSubnet 10.244.0.0/16, NetworkPolicy enforced) |
| Add-ons | metrics-server v0.9.1 (`--kubelet-insecure-tls`), Gateway API v1.7.0 CRDs (standard channel), StorageClass `standard` |
| Terminal `cka-jump` | Ubuntu 24.04, user `candidate`: kubectl v1.36.4 + `k` alias + completion, helm, jq, yq, tmux, vim, nano |
| Host tools (`~/.local/bin`) | kind v0.33.0, kubectl v1.37.3, helm v4.3.3 |

Versions are pinned in `lib/common.sh`. Node containers are capped on memory/CPU (`docker update`) and no
cluster ports are published on the host, because the VM is shared with other services.

## Quick start

```bash
./lab up          # cluster, add-ons, terminal and agent (~4 min)
./lab shell       # open the exam-like terminal
```

Inside the terminal (`./lab shell`):

```bash
lab list                # tasks
lab start 3             # issue task 3 — the statement is printed right away
lab random net          # or a random one (ts | arch | net | work | storage)
question                # show the current task statement again
hint                    # each call reveals the next hint level (3 levels)
ssh controlplane        # then sudo -i  (same for: ssh node01)
lab check 3             # check: ✔/✘ per item and a score
lab clean 3             # remove the task
```

Logging into `./lab shell` prints the statement of the most recently issued task (and lists other active ones).

## `./lab` commands on the VM

| Command | What it does |
|---|---|
| `up` / `down` / `reset` | create / delete / recreate everything (cluster, terminal, agent) |
| `status` | nodes, unhealthy pods, active tasks |
| `list` | tasks: domain, weight, last result, what it trains |
| `start N` / `random [domain]` | prepare a task and print its statement (setup output goes to `.state/logs/NN.log`) |
| `task N` | print the statement |
| `check N` | run the checks; result and time are appended to `.state/results.tsv` |
| `hint N` | next hint level (1 — where to look, 2 — what is wrong, 3 — almost the solution) |
| `solution N` | full solution |
| `clean N` | remove everything the task created |
| `exam new [K] [--with-upgrade]` / `exam status` / `exam end` | exam of K tasks (default 10) weighted by domain, ~7 min per task, score in % (pass mark 66%) |
| `shell` | exam-like terminal (jump host) |
| `ssh cp` / `ssh w` | maintenance shell on a node, directly as root |
| `agent [stop]` | start / stop the agent that serves `lab` commands from the terminal |

From the terminal you can run `list, status, start, random, task, check, clean, exam`. `solution`, `reset`, `down`
and the rest are VM-only: the terminal has no Docker access; it hands commands to an agent (`lib/agent.sh`, systemd
user service `cka-lab-agent`) that runs only whitelisted commands. Request log: `.state/logs/agent.log`.

## Tasks

| # | Domain | Task |
|---|---|---|
| 01 | Troubleshooting | kube-apiserver does not start |
| 02 | Troubleshooting | Node node01 is NotReady |
| 03 | Troubleshooting | Service without endpoints |
| 04 | Troubleshooting | Deployment in CreateContainerConfigError |
| 05 | Troubleshooting | Pods cannot resolve services by name |
| 06 | Cluster Architecture | kubeadm cluster upgrade 1.36 → 1.37 (**irreversible**, run `./lab reset` afterwards) |
| 07 | Cluster Architecture | etcd backup and restore |
| 08 | Cluster Architecture | Static pod on the worker |
| 09 | Cluster Architecture | RBAC for a ServiceAccount |
| 10 | Cluster Architecture | Helm: install, upgrade, rollback |
| 11 | Cluster Architecture | Kustomize overlay (files: `~/work/t11` in the terminal, `work/t11` on the VM) |
| 12 | Services & Networking | NetworkPolicy (verified with real traffic) |
| 13 | Services & Networking | NodePort Service |
| 14 | Services & Networking | Migrate Ingress → Gateway API |
| 15 | Workloads & Scheduling | Pod Pending: nodeSelector and taint |
| 16 | Workloads & Scheduling | Native sidecar for logs |
| 17 | Workloads & Scheduling | HPA shows `<unknown>` |
| 18 | Storage | hostPath PV, PVC and pod |
| 19 | Storage | StorageClass `fast` as the default |
| 20 | Workloads & Scheduling | Rolling update and rollback |
| 21 | Services & Networking | Ingress: path-based routing |
| 22 | Troubleshooting | node01 lost contact with the API server |
| 23 | Troubleshooting | Pods do not start: ImagePullBackOff |
| 24 | Cluster Architecture | ClusterRole for monitoring |

Each task has its own namespace `tNN`. Tasks 01, 02, 05, 06, 07, 15, 22 break shared components (control plane,
DNS, a taint on the worker): solve them one at a time and `clean` before starting another task.

Notes:
- **07** — after etcd is switched, the control plane components restart; this takes 2–4 minutes (after many
  repeats in a row kubelet back-off can stretch it to 5 minutes).
- **06** — excluded from exam mode and `random` by default.

Tasks 20–24 are adapted from the previous version of this lab, which ran on KVM/libvirt (kept in git history
under the tag `kvm-legacy`).

## Results

`.state/results.tsv`: date, task, domain, checks passed/total, solving time (from `start` to `check`),
mode (practice/exam), number of hint levels taken.

## Adding a task

Copy any `tasks/NN-slug.sh` under a new number. Fields: `TITLE`, `DOMAIN` (one of the five domain names),
`WEIGHT`, `SUMMARY`; functions `task`, `setup`, `check`, `hint` (levels separated by a `---` line), `solution`,
`cleanup`; optional `solve` (executable solution for self-tests), `DISRUPTIVE=1`, `BROKEN="reason"`.
Call kubectl/helm only through `k`/`hlm` from `lib/common.sh` — they are pinned to the `kind-cka` context.

Self-test a task: `./lab _selftest N` (setup → check must fail → solve → check must pass → cleanup).

## Layout

```
lab                     CLI
lib/common.sh           versions, k/hlm/on wrappers, check framework
lib/agent.sh            agent serving lab commands from the terminal
tasks/NN-*.sh           tasks
cluster/kind.yaml       kind configuration
cluster/jumphost/       terminal image; bin/ (question, hint, lab, login.sh) is mounted, no rebuild needed
work/                   task working files (= ~/work in the terminal)
.state/                 results, logs, active tasks, rendered statements and hints
CLAUDE.md               rules for Claude as the examiner (local, not tracked in git)
```
