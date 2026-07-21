#!/usr/bin/env bash
set -euo pipefail
# ---------------------------------------------------------------------------
# Provision a Sander van Vugt CKA sample-exam environment as a pre-built,
# running Kubernetes cluster. Clones the existing ubuntu-22.04-cka-k8s.qcow2
# image (k8s 1.34 binaries + images pre-pulled), so a full exam environment
# comes up in a few minutes.
#
#   EXAM=1 bash provision-exam.sh   # 5 nodes: control1 control2 control3 worker1 worker2
#   EXAM=2 bash provision-exam.sh   # 3 nodes: control worker1 worker2
#
# See topology.sh for RAM/HA knobs and README.md for details.
# ---------------------------------------------------------------------------

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/topology.sh"

VIRSH="virsh --connect qemu:///system"

# --- remote command helpers (all cluster ops run as root via sudo bash) ------
run_root() { local ip="$1"; shift; $SSH "ubuntu@${ip}" sudo bash "$@"; }
run_user() { local ip="$1"; shift; $SSH "ubuntu@${ip}" bash "$@"; }

preflight() {
  [[ -f "$K8S_IMAGE" ]] || { error "k8s base image not found: ${K8S_IMAGE}"; exit 1; }
  [[ -f "$KEY_FILE"  ]] || { error "SSH key not found: ${KEY_FILE} — run ../02-cloud-init.sh first"; exit 1; }
  [[ -f "$KEY_PUB"   ]] || { error "SSH pubkey not found: ${KEY_PUB}"; exit 1; }
  command -v virt-install &>/dev/null || { error "virt-install not installed"; exit 1; }
}

# Best-effort: enable KSM so the host *can* dedup identical guest pages across
# the clones. Note this only helps if QEMU advises its guest RAM mergeable
# (mem-merge / sharepages) — on some hosts it does nothing and the HA cluster
# leans on host swap instead. Harmless either way.
enable_ksm() {
  if sudo test -w /sys/kernel/mm/ksm/run 2>/dev/null; then
    echo 1   | sudo tee /sys/kernel/mm/ksm/run             >/dev/null 2>&1 || true
    echo 100 | sudo tee /sys/kernel/mm/ksm/sleep_millisecs >/dev/null 2>&1 || true
    ok "KSM enabled (best-effort dedup across the ${#NODES[@]} clones)"
  fi
}

reset_existing() {
  local node
  for node in "${NODES[@]}"; do
    if $VIRSH dominfo "$node" &>/dev/null; then
      warn "Removing existing VM '${node}'..."
      $VIRSH destroy "$node" &>/dev/null || true
      $VIRSH undefine "$node" --remove-all-storage &>/dev/null || true
    fi
  done
}

create_network() {
  if $VIRSH net-info "$NETWORK" &>/dev/null; then
    ok "Network '${NETWORK}' already defined"
  else
    info "Defining network '${NETWORK}' (${NET_PREFIX}.0/24)..."
    $VIRSH net-define /dev/stdin <<EOF
<network>
  <name>${NETWORK}</name>
  <forward mode='nat'/>
  <bridge name='${BRIDGE}' stp='on' delay='0'/>
  <ip address='${GATEWAY}' prefix='24'>
    <dhcp>
      <range start='${NET_PREFIX}.100' end='${NET_PREFIX}.200'/>
${NET_DHCP_HOSTS}
    </dhcp>
  </ip>
</network>
EOF
    ok "Network defined"
  fi
  # Idempotent: starting an already-active network is harmless (ignore the error).
  if $VIRSH net-start "$NETWORK" >/dev/null 2>&1; then ok "Network started"
  else ok "Network already active"; fi
  $VIRSH net-autostart "$NETWORK" >/dev/null 2>&1 || true
  ok "Autostart set"
}

# Pre-create the seed storage pool so parallel virt-installs don't race to
# create the implicit pool named after the seed directory (basename exam-seeds).
ensure_seeds_pool() {
  mkdir -p "$SEEDS_DIR"
  if ! $VIRSH pool-info "$SEEDS_POOL" &>/dev/null; then
    $VIRSH pool-create-as "$SEEDS_POOL" dir --target "$SEEDS_DIR" &>/dev/null \
      || $VIRSH pool-start "$SEEDS_POOL" &>/dev/null || true
  fi
  $VIRSH pool-refresh "$SEEDS_POOL" &>/dev/null || true
}

generate_seed() {
  local node="$1"
  local dir="${SEEDS_DIR}/${node}"
  local iso="${SEEDS_DIR}/${node}-seed.iso"
  mkdir -p "$dir"

  {
    echo "#cloud-config"
    echo "hostname: ${node}"
    echo "fqdn: ${node}"
    echo "preserve_hostname: false"
    echo "ssh_authorized_keys:"
    printf '  - %s\n' "$(cat "$KEY_PUB")"
    [[ -f "$HOST_KEY_PUB" ]] && printf '  - %s\n' "$(cat "$HOST_KEY_PUB")"
    # Rewrite /etc/hosts cleanly (the base image bakes stale cka-* entries)
    echo "write_files:"
    echo "  - path: /etc/hosts"
    echo "    permissions: '0644'"
    echo "    owner: root:root"
    echo "    content: |"
    echo "      127.0.0.1 localhost"
    echo "      127.0.1.1 ${node}"
    local n
    for n in "${NODES[@]}"; do
      echo "      ${NODE_IP[$n]} ${n}"
    done
    echo "      ::1 localhost ip6-localhost ip6-loopback"
  } > "${dir}/user-data"

  # Fresh instance-id forces cloud-init to run on the clone (not skip as "done")
  cat > "${dir}/meta-data" <<EOF
instance-id: ${node}-$(date +%s)
local-hostname: ${node}
EOF

  if command -v cloud-localds &>/dev/null; then
    cloud-localds "$iso" "${dir}/user-data" "${dir}/meta-data"
  else
    genisoimage -output "$iso" -volid cidata -joliet -rock \
      "${dir}/user-data" "${dir}/meta-data" &>/dev/null
  fi
}

generate_all_seeds() {
  info "Generating cloud-init seeds for: ${NODES[*]}"
  local node
  for node in "${NODES[@]}"; do generate_seed "$node"; done
  $VIRSH pool-refresh "$SEEDS_POOL" &>/dev/null || true
  ok "Seeds ready in ${SEEDS_DIR}"
}

clone_and_boot() {
  local node="$1"
  local ram="${NODE_RAM[$node]}" mac="${NODE_MAC[$node]}"
  local seed="${SEEDS_DIR}/${node}-seed.iso"
  local disk="/var/lib/libvirt/images/${node}.qcow2"

  sudo test -f "$disk" && sudo rm -f "$disk"
  # CoW clone inherits the backing image's virtual size (do NOT pass a size).
  sudo qemu-img create -f qcow2 -F qcow2 -b "$K8S_IMAGE" "$disk" >/dev/null

  virt-install \
    --connect qemu:///system \
    --name "$node" \
    --ram "$ram" \
    --vcpus 2 \
    --os-variant "$OS_VARIANT" \
    --disk "path=${disk},bus=virtio,format=qcow2" \
    --disk "${seed},device=cdrom,bus=sata" \
    --network "network=${NETWORK},model=virtio,mac=${mac}" \
    --graphics none --noautoconsole --import >/dev/null
}

wait_for_ssh() {
  local node="$1" ip="${NODE_IP[$node]}" elapsed=0
  until $SSH "ubuntu@${ip}" hostname &>/dev/null; do
    if [[ $elapsed -ge $SSH_TIMEOUT ]]; then
      error "Timeout waiting for SSH on ${node} (${ip})"; return 1
    fi
    sleep 10; elapsed=$((elapsed + 10)); printf '.'
  done
  echo ""
}

provision_all_vms() {
  info "Cloning $(basename "$K8S_IMAGE") and booting ${#NODES[@]} VMs in parallel..."
  declare -A pids=()
  local node
  for node in "${NODES[@]}"; do
    ( clone_and_boot "$node" && wait_for_ssh "$node" ) &
    pids[$node]=$!
  done
  local failed=0
  for node in "${NODES[@]}"; do
    if wait "${pids[$node]}"; then ok "${node} reachable (${NODE_IP[$node]})"
    else error "${node} failed to provision"; failed=1; fi
  done
  [[ $failed -eq 0 ]] || exit 1
  for node in "${NODES[@]}"; do $VIRSH autostart "$node" &>/dev/null || true; done
}

init_primary() {
  info "Initialising control plane on ${PRIMARY} (${PRIMARY_IP})..."
  local extra=""
  if [[ "$EXAM1_HA" == "1" && ${#CONTROL_NODES[@]} -gt 1 ]]; then
    extra="--control-plane-endpoint ${PRIMARY_IP}:6443 --upload-certs"
    info "HA mode: control2/control3 will join as additional control planes"
  fi
  # Unquoted heredoc: POD_CIDR / PRIMARY_IP / extra are interpolated locally.
  # (Passing them as `bash -s --` positionals fails over SSH — argv is joined
  # into one string and re-split remotely, dropping empty/multi-word args.)
  run_root "$PRIMARY_IP" <<REMOTE
set -euo pipefail
if [ -f /etc/kubernetes/admin.conf ]; then
  echo "control plane already initialised — skipping"; exit 0
fi
kubeadm init --pod-network-cidr=${POD_CIDR} --apiserver-advertise-address=${PRIMARY_IP} ${extra}
REMOTE
  run_user "$PRIMARY_IP" <<'REMOTE'
set -euo pipefail
mkdir -p "$HOME/.kube"
sudo cp -f /etc/kubernetes/admin.conf "$HOME/.kube/config"
sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"
REMOTE
  ok "Control plane initialised"
}

install_calico() {
  info "Applying Calico CNI (v3.32.0)..."
  run_user "$PRIMARY_IP" -s -- "$CALICO_MANIFEST" <<'REMOTE'
set -euo pipefail
export KUBECONFIG=$HOME/.kube/config
MANIFEST="$1"
if kubectl get daemonset calico-node -n kube-system &>/dev/null; then
  echo "Calico already installed — skipping"; exit 0
fi
kubectl apply -f "$MANIFEST"
REMOTE
  ok "Calico applied"
}

wait_cp_pods() {
  info "Waiting for control-plane pods to be Running..."
  run_user "$PRIMARY_IP" <<'REMOTE'
set -euo pipefail
export KUBECONFIG=$HOME/.kube/config
for i in $(seq 1 60); do
  not_running=$(kubectl get pods -n kube-system --no-headers 2>/dev/null | grep -vc 'Running\|Completed' || true)
  [[ "$not_running" -eq 0 ]] && { echo "control-plane pods Running"; exit 0; }
  echo "waiting... (${not_running} not yet Running)"; sleep 10
done
echo "timeout waiting for control-plane pods" >&2; exit 1
REMOTE
  ok "Control-plane pods Running"
}

join_nodes() {
  local wjoin certkey=""
  wjoin="$($SSH "ubuntu@${PRIMARY_IP}" "sudo kubeadm token create --print-join-command 2>/dev/null")"
  if [[ "$EXAM1_HA" == "1" && ${#CONTROL_NODES[@]} -gt 1 ]]; then
    certkey="$($SSH "ubuntu@${PRIMARY_IP}" "sudo kubeadm init phase upload-certs --upload-certs 2>/dev/null | awk 'NF{l=\$0} END{print l}'")"
  fi

  local node ip role cmd
  for node in "${NODES[@]}"; do
    [[ "$node" == "$PRIMARY" ]] && continue
    ip="${NODE_IP[$node]}"; role="${NODE_JOINROLE[$node]}"; cmd="$wjoin"
    if [[ "$role" == "controlplane" ]]; then
      cmd="${wjoin} --control-plane --certificate-key ${certkey} --apiserver-advertise-address=${ip}"
    fi
    info "Joining ${node} (${ip}) as ${role}..."
    # Unquoted heredoc: ${cmd} (the full multi-word join command) is
    # interpolated locally — it cannot survive as an SSH `bash -s --` positional.
    run_root "$ip" <<REMOTE
set -euo pipefail
if [ -f /etc/kubernetes/kubelet.conf ]; then echo "already joined — skipping"; exit 0; fi
${cmd}
REMOTE
    ok "${node} joined"
  done
}

# Give every *control* node a working kubeconfig so kubectl (and the grade
# scripts) run from any of them — even the ones that joined as workers.
distribute_kubeconfig() {
  [[ ${#CONTROL_NODES[@]} -gt 1 ]] || return 0
  local tmp="${SEEDS_DIR}/.admin.conf"
  $SSH "ubuntu@${PRIMARY_IP}" "sudo cat /etc/kubernetes/admin.conf" > "$tmp"
  local node ip
  for node in "${CONTROL_NODES[@]:1}"; do
    ip="${NODE_IP[$node]}"
    $SCP "$tmp" "ubuntu@${ip}:/tmp/admin.conf" >/dev/null
    run_user "$ip" <<'REMOTE'
set -euo pipefail
mkdir -p "$HOME/.kube"
cp -f /tmp/admin.conf "$HOME/.kube/config"
chmod 600 "$HOME/.kube/config"
rm -f /tmp/admin.conf
REMOTE
    ok "kubeconfig distributed to ${node}"
  done
  rm -f "$tmp"
}

clone_course_repo() {
  info "Cloning ${COURSE_REPO} onto control node(s)..."
  local node ip
  for node in "${CONTROL_NODES[@]}"; do
    ip="${NODE_IP[$node]}"
    run_user "$ip" -s -- "$COURSE_REPO" <<'REMOTE'
set -euo pipefail
REPO="$1"
if ! command -v git &>/dev/null; then
  sudo apt-get update -qq && sudo apt-get install -y git -qq
fi
if [ -d "$HOME/cka/.git" ]; then
  git -C "$HOME/cka" pull --ff-only || true
else
  rm -rf "$HOME/cka"
  git clone --depth 1 "$REPO" "$HOME/cka"
fi
REMOTE
    ok "sandervanvugt/cka present at ~/cka on ${node}"
  done
}

verify_cluster() {
  info "Verifying ${#NODES[@]} nodes are Ready..."
  run_user "$PRIMARY_IP" -s -- "${#NODES[@]}" <<'REMOTE'
set -euo pipefail
export KUBECONFIG=$HOME/.kube/config
WANT="$1"
for i in $(seq 1 40); do
  ready=$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready' || true)
  if [[ "$ready" -eq "$WANT" ]]; then
    echo "All ${WANT} nodes Ready:"; kubectl get nodes; exit 0
  fi
  echo "waiting for nodes... (${ready}/${WANT} Ready)"; sleep 10
done
echo "timeout waiting for nodes" >&2; kubectl get nodes; exit 1
REMOTE
}

summary() {
  echo "========================================"
  ok "Exam ${EXAM} environment is up (${#NODES[@]} nodes)"
  echo ""
  info "SSH access:"
  local node
  for node in "${NODES[@]}"; do
    printf '  ssh -i %s ubuntu@%s   # %s\n' "$KEY_FILE" "${NODE_IP[$node]}" "$node"
  done
  echo ""
  info "Run the sample-exam grader from the control node:"
  echo "  ssh -i ${KEY_FILE} ubuntu@${PRIMARY_IP}"
  echo "  cd ~/cka && bash exam${EXAM}-grade.sh"
  echo "========================================"
}

main() {
  echo "========================================"
  echo " CKA Sample Exam ${EXAM} — provisioning ${#NODES[@]} nodes"
  echo " Nodes: ${NODES[*]}"
  if [[ "$EXAM" == "1" ]]; then
    if [[ "$EXAM1_HA" == "1" ]]; then
      warn "Real 3-control-plane HA — over-commits RAM on an ~8GB host (KSM will help)"
    else
      info "control2/control3 join as workers (grader checks names+count, not CP role)"
    fi
  fi
  echo "========================================"

  preflight
  [[ "$EXAM" == "1" ]] && enable_ksm
  reset_existing
  create_network
  ensure_seeds_pool
  generate_all_seeds
  provision_all_vms

  init_primary
  install_calico
  wait_cp_pods
  join_nodes
  distribute_kubeconfig
  clone_course_repo
  verify_cluster
  summary
}

main "$@"
