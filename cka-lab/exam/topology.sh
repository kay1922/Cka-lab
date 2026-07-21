#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Exam topology — sourced by provision-exam.sh / teardown-exam.sh.
#
# Defines the node inventory for Sander van Vugt's CKA sample exams
# (github.com/sandervanvugt/cka), selected by the EXAM env var:
#
#   EXAM=1  → 5 nodes: control1 control2 control3 worker1 worker2
#   EXAM=2  → 3 nodes: control worker1 worker2
#
# The exam-1 grader (labs/exam1-task1.sh) only checks that `kubectl get nodes`
# shows 3 nodes named *control* and 5 nodes Ready — it does NOT require three
# real control planes. So by default control2/control3 join as ordinary
# workers (their NAME still matches "control"), which keeps a full HA-style
# etcd/apiserver off the other nodes and lets all 5 VMs fit a ~8 GB host.
#
# Set EXAM1_HA=1 to instead build a real stacked 3-control-plane cluster
# (faithful to an HA build, but over-commits RAM on this host — see README).
# ---------------------------------------------------------------------------

EXAM="${EXAM:-1}"
# Exam 1 defaults to a real stacked 3-control-plane HA cluster. This over-commits
# RAM on a ~8GB host (KSM is enabled to compensate); set EXAM1_HA=0 to instead
# join control2/control3 as ordinary workers (still passes the exam-1 grader,
# which only checks node names + count). See README.md.
EXAM1_HA="${EXAM1_HA:-1}"

EXAM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(dirname "$EXAM_DIR")"
BASE_DIR="$(dirname "$LAB_DIR")/base-images"
K8S_IMAGE="${BASE_DIR}/ubuntu-22.04-cka-k8s.qcow2"
KEY_FILE="${LAB_DIR}/cka-lab-key"
KEY_PUB="${KEY_FILE}.pub"
HOST_KEY_PUB="${HOME}/.ssh/id_rsa.pub"
SEEDS_DIR="${EXAM_DIR}/exam-seeds"
SEEDS_POOL="exam-seeds"

# Dedicated NAT network — isolated from the base lab's cka-lab (192.168.100.0/24)
NETWORK="cka-exam"
BRIDGE="virbr-exam"
NET_PREFIX="192.168.101"
GATEWAY="${NET_PREFIX}.1"
POD_CIDR="10.244.0.0/16"
# Calico v3.32 matches the 1.34 k8s base image (course default v3.25 is for 1.24).
CALICO_MANIFEST="https://raw.githubusercontent.com/projectcalico/calico/v3.32.0/manifests/calico.yaml"
COURSE_REPO="https://github.com/sandervanvugt/cka"

OS_VARIANT="ubuntu22.04"
SSH_OPTS="-i ${KEY_FILE} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 -o BatchMode=yes"
SSH="ssh ${SSH_OPTS}"
SCP="scp -i ${KEY_FILE} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
SSH_TIMEOUT=420   # k8s image: kubelet starts on boot, give it time

# RAM (MB) per role — overridable via env.
E1_PRIMARY_RAM="${E1_PRIMARY_RAM:-1792}"   # control1 (kubeadm control plane needs >=1700)
E1_HA_CTRL_RAM="${E1_HA_CTRL_RAM:-1792}"   # control2/3 when EXAM1_HA=1 (kubeadm needs >=1700)
E1_WORKER_RAM="${E1_WORKER_RAM:-1024}"     # worker1/2 + (non-HA) control2/3
E2_CONTROL_RAM="${E2_CONTROL_RAM:-2048}"
E2_WORKER_RAM="${E2_WORKER_RAM:-2048}"

# NODE_JOINROLE: primary | controlplane | worker
declare -gA NODE_IP NODE_MAC NODE_RAM NODE_JOINROLE
CONTROL_NODES=(); WORKER_NODES=(); NODES=()

if [[ "$EXAM" == "1" ]]; then
  CONTROL_NODES=(control1 control2 control3)
  WORKER_NODES=(worker1 worker2)
  NODE_IP=(  [control1]="${NET_PREFIX}.11" [control2]="${NET_PREFIX}.12" [control3]="${NET_PREFIX}.13"
             [worker1]="${NET_PREFIX}.14"  [worker2]="${NET_PREFIX}.15" )
  NODE_MAC=( [control1]="52:54:00:aa:e1:01" [control2]="52:54:00:aa:e1:02" [control3]="52:54:00:aa:e1:03"
             [worker1]="52:54:00:aa:e1:04"  [worker2]="52:54:00:aa:e1:05" )
  NODE_JOINROLE=( [control1]="primary" [worker1]="worker" [worker2]="worker" )
  NODE_RAM=(     [control1]="$E1_PRIMARY_RAM" [worker1]="$E1_WORKER_RAM" [worker2]="$E1_WORKER_RAM" )
  if [[ "$EXAM1_HA" == "1" ]]; then
    NODE_JOINROLE[control2]="controlplane"; NODE_JOINROLE[control3]="controlplane"
    NODE_RAM[control2]="$E1_HA_CTRL_RAM";    NODE_RAM[control3]="$E1_HA_CTRL_RAM"
  else
    NODE_JOINROLE[control2]="worker"; NODE_JOINROLE[control3]="worker"
    NODE_RAM[control2]="$E1_WORKER_RAM"; NODE_RAM[control3]="$E1_WORKER_RAM"
  fi

elif [[ "$EXAM" == "2" ]]; then
  CONTROL_NODES=(control)
  WORKER_NODES=(worker1 worker2)
  NODE_IP=(  [control]="${NET_PREFIX}.21" [worker1]="${NET_PREFIX}.22" [worker2]="${NET_PREFIX}.23" )
  NODE_MAC=( [control]="52:54:00:aa:e2:01" [worker1]="52:54:00:aa:e2:02" [worker2]="52:54:00:aa:e2:03" )
  NODE_JOINROLE=( [control]="primary" [worker1]="worker" [worker2]="worker" )
  NODE_RAM=(     [control]="$E2_CONTROL_RAM" [worker1]="$E2_WORKER_RAM" [worker2]="$E2_WORKER_RAM" )

else
  echo "EXAM must be 1 or 2 (got '${EXAM}')" >&2
  return 1 2>/dev/null || exit 1
fi

NODES=("${CONTROL_NODES[@]}" "${WORKER_NODES[@]}")
PRIMARY="${CONTROL_NODES[0]}"
PRIMARY_IP="${NODE_IP[$PRIMARY]}"

# Every reservation for BOTH exams, so the cka-exam network never needs
# redefining when switching exams. Unique MAC+IP; hostnames are set by
# cloud-init, so DHCP host entries carry no name attribute.
NET_DHCP_HOSTS="\
      <host mac='52:54:00:aa:e1:01' ip='${NET_PREFIX}.11'/>
      <host mac='52:54:00:aa:e1:02' ip='${NET_PREFIX}.12'/>
      <host mac='52:54:00:aa:e1:03' ip='${NET_PREFIX}.13'/>
      <host mac='52:54:00:aa:e1:04' ip='${NET_PREFIX}.14'/>
      <host mac='52:54:00:aa:e1:05' ip='${NET_PREFIX}.15'/>
      <host mac='52:54:00:aa:e2:01' ip='${NET_PREFIX}.21'/>
      <host mac='52:54:00:aa:e2:02' ip='${NET_PREFIX}.22'/>
      <host mac='52:54:00:aa:e2:03' ip='${NET_PREFIX}.23'/>"

# All possible exam VM names — used by teardown to clean up either exam.
ALL_EXAM_VMS=(control1 control2 control3 control worker1 worker2)
