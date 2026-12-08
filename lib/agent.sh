#!/usr/bin/env bash
# cka-lab agent: runs whitelisted ./lab commands requested from the jump host.
# The jump host has no docker access (by design: the docker socket = root on this shared host).
# It writes a request file into .state/rpc/req/<id> (one argument per line); the agent runs
# ./lab with those arguments (as an array, no eval), streams output to .state/rpc/resp/<id>.out
# and writes the exit code to .state/rpc/resp/<id>.done. Requests run one at a time.
set -uo pipefail
LAB_DIR="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
RPC="$LAB_DIR/.state/rpc"
mkdir -p "$RPC/req" "$RPC/resp"

allowed() { # validate the whole argument vector
  local cmd="${1:-}"; shift || true
  case "$cmd" in
    list|status) (( $# == 0 )) ;;
    start|task|check|clean) (( $# == 1 )) && [[ "$1" =~ ^[0-9]{1,2}$ ]] ;;
    random) (( $# <= 1 )) && [[ "${1:-}" =~ ^(|ts|arch|net|work|storage)$ ]] ;;
    exam)
      case "${1:-status}" in
        status|end) (( $# <= 1 )) ;;
        new) shift; local a; for a in "$@"; do [[ "$a" =~ ^([0-9]{1,2}|--with-upgrade)$ ]] || return 1; done ;;
        *) return 1 ;;
      esac ;;
    *) return 1 ;;
  esac
}

# drop stale responses (older than a day)
find "$RPC/resp" -type f -mmin +1440 -delete 2>/dev/null

while true; do
  for req in "$RPC"/req/*; do
    [[ -f "$req" ]] || continue
    id="$(basename "$req")"
    [[ "$id" =~ ^[A-Za-z0-9._-]+$ ]] || { rm -f "$req"; continue; }
    mapfile -t args <"$req"; rm -f "$req"
    out="$RPC/resp/$id.out"; : >"$out"
    if allowed "${args[@]}"; then
      echo "$(date -Is) run: ${args[*]}" >>"$LAB_DIR/.state/logs/agent.log"
      ( cd "$LAB_DIR" && ./lab "${args[@]}" ) >>"$out" 2>&1 </dev/null
      rc=$?
    else
      echo "Команда не разрешена из jump-хоста: ${args[*]}" >>"$out"
      echo "Разрешены: list, status, start N, random [ts|arch|net|work|storage], task N, check N, clean N, exam [new [K] [--with-upgrade]|status|end]" >>"$out"
      echo "Подсказки — командой hint; решение — у экзаменатора." >>"$out"
      rc=2
    fi
    echo "$rc" >"$RPC/resp/$id.done"
  done
  sleep 0.5
done
