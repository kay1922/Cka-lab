# shellcheck shell=bash
# Common helpers for ./lab and tasks/*.sh. Sourced, not executed.

LAB_DIR="${LAB_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export PATH="$HOME/.local/bin:$PATH"

# ---- pinned versions (verified 2026-12-07) ---------------------------------
CLUSTER="${CLUSTER:-cka}"
CTX="kind-${CLUSTER}"
KIND_VERSION="v0.33.0"
K8S_VERSION="v1.36.4"          # CKA curriculum = v1.37; one minor lower so task 6 (upgrade) works
K8S_UPGRADE_MINOR="v1.37"      # target minor for task 6
NODE_IMAGE="kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed"
CALICO_VERSION="v3.33.1"
GATEWAY_API_VERSION="v1.7.0"
METRICS_SERVER_VERSION="v0.9.1"

CP="${CLUSTER}-control-plane"
W="${CLUSTER}-worker"
JUMP="${CLUSTER}-jump"                      # exam-like terminal container (./lab shell)
JUMP_IMAGE="cka-lab/jumphost:${K8S_VERSION}"
YQ_VERSION="v4.54.3"
HELM_VERSION="v4.3.3"
STATE="$LAB_DIR/.state"
WORK="$LAB_DIR/work"          # files the student edits on the VM (kustomize etc.)
RESULTS="$STATE/results.tsv"
mkdir -p "$STATE/logs" "$STATE/active" "$STATE/questions" "$STATE/hints" "$STATE/progress" "$STATE/rpc/req" "$STATE/rpc/resp" "$WORK"

# Images used by tasks (pinned tags)
IMG_NGINX="nginx:1.27-alpine"
IMG_BUSYBOX="busybox:1.37"

# ---- context-safe wrappers --------------------------------------------------
# Every call is pinned to kind-$CLUSTER, regardless of current-context.
k()    { kubectl --context "$CTX" "$@"; }
hlm()  { helm --kube-context "$CTX" "$@"; }
# run a command inside a node container (as root)
on()   { local n="$1"; shift; docker exec -i "$n" bash -c "$*"; }
oncp() { on "$CP" "$@"; }
# run a command in the jump host as the candidate user
jump() { docker exec -i -u candidate "$JUMP" "$@"; }
onw()  { on "$W" "$@"; }

c_red=$'\e[31m'; c_grn=$'\e[32m'; c_yel=$'\e[33m'; c_dim=$'\e[2m'; c_bold=$'\e[1m'; c_off=$'\e[0m'
info() { echo "${c_dim}[lab]${c_off} $*" >&2; }
warn() { echo "${c_yel}[lab]${c_off} $*" >&2; }
die()  { echo "${c_red}[lab] $*${c_off}" >&2; exit 1; }

cluster_exists() { kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; }
api_ok() { k get --raw=/readyz --request-timeout=5s >/dev/null 2>&1; }

# wait_for <timeout_s> <cmd...>  — poll until cmd succeeds
wait_for() {
  local t="$1"; shift; local end=$((SECONDS + t))
  until "$@" >/dev/null 2>&1; do
    (( SECONDS >= end )) && return 1
    sleep 3
  done
}

wait_api() { wait_for "${1:-180}" api_ok; }

# recreate namespace for a task (fresh state)
ns_fresh() {
  local ns="$1"
  k delete ns "$ns" --ignore-not-found --wait=true --timeout=300s >/dev/null 2>&1 || true
  k create ns "$ns" >/dev/null
}

# run a throwaway check pod command: in_pod <ns> <pod> <cmd...>
in_pod() { local ns="$1" pod="$2"; shift 2; k -n "$ns" exec "$pod" -- "$@"; }

# ---- check framework --------------------------------------------------------
CK_PASS=0; CK_TOTAL=0; CK_FAILED=()
# ck "description" <command...>   — command runs in a subshell, output hidden
ck() {
  local desc="$1"; shift
  CK_TOTAL=$((CK_TOTAL + 1))
  if ( "$@" ) >/dev/null 2>&1; then
    CK_PASS=$((CK_PASS + 1)); echo "  ${c_grn}✔${c_off} $desc"
  else
    CK_FAILED+=("$desc"); echo "  ${c_red}✘${c_off} $desc"
  fi
}
# ck_eq "description" <expected> <command...>  — compares trimmed stdout
ck_eq() {
  local desc="$1" exp="$2"; shift 2
  _eq() { local got; got="$("$@" 2>/dev/null | tr -d '\r' | sed 's/[[:space:]]*$//')"; [[ "$got" == "$exp" ]]; }
  ck "$desc" _eq "$@"
}
# jp <args...> <jsonpath> — shorthand for kubectl get -o jsonpath
jp() { local path="${*: -1}"; k get "${@:1:$#-1}" -o "jsonpath=$path"; }
