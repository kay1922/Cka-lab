#!/usr/bin/env bash
set -euo pipefail
# ---------------------------------------------------------------------------
# Tear down the CKA sample-exam environment.
#
#   bash teardown-exam.sh              # destroy all exam VMs (either exam set)
#   REMOVE_NET=1 bash teardown-exam.sh # also remove the cka-exam network + seeds
#
# Destroys every possible exam VM (control1/2/3, control, worker1/2) so it
# cleans up regardless of which exam was running. Leaves the base lab
# (cka-lab network, cka-* VMs) and the base images untouched.
# ---------------------------------------------------------------------------

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/topology.sh"

VIRSH="virsh --connect qemu:///system"

destroy_vms() {
  local node
  for node in "${ALL_EXAM_VMS[@]}"; do
    if $VIRSH dominfo "$node" &>/dev/null; then
      info "Destroying VM '${node}'..."
      $VIRSH destroy "$node" &>/dev/null || true
      $VIRSH undefine "$node" --remove-all-storage &>/dev/null || true
      ok "'${node}' removed"
    fi
  done
}

remove_network() {
  if $VIRSH net-info "$NETWORK" &>/dev/null; then
    info "Removing network '${NETWORK}'..."
    $VIRSH net-destroy "$NETWORK" &>/dev/null || true
    $VIRSH net-undefine "$NETWORK" &>/dev/null || true
    ok "Network '${NETWORK}' removed"
  fi
  if $VIRSH pool-info "$SEEDS_POOL" &>/dev/null; then
    $VIRSH pool-destroy "$SEEDS_POOL" &>/dev/null || true
    $VIRSH pool-undefine "$SEEDS_POOL" &>/dev/null || true
  fi
  rm -rf "$SEEDS_DIR"
  ok "Seeds removed"
}

main() {
  echo "========================================"
  echo " CKA Sample Exam — teardown"
  echo "========================================"
  destroy_vms
  if [[ "${REMOVE_NET:-}" == "1" ]]; then
    remove_network
  else
    info "Network '${NETWORK}' left in place (use REMOVE_NET=1 to remove it)"
  fi
  echo "========================================"
  ok "Teardown complete"
  echo "========================================"
}

main "$@"
