# shellcheck shell=bash
TITLE="Helm: install, upgrade, rollback"
DOMAIN="Cluster Architecture"
WEIGHT=5
SUMMARY="Helm: repo add, install, upgrade, history, rollback"

REPO_URL="https://stefanprodan.github.io/podinfo"

task() { cat <<EOF
Терминал: helm, kubectl · Namespace: $NS

Задание:
1) Добавь Helm-репозиторий с именем podinfo и адресом $REPO_URL
2) Установи чарт podinfo/podinfo в namespace $NS как релиз web с replicaCount=2.
3) Обнови релиз web, задав replicaCount=3 (тот же чарт).
4) Откати релиз web к ревизии 1.

Готово, когда: helm -n $NS history web показывает 3 ревизии (install, upgrade, rollback),
текущая ревизия — откат на 1, deployment релиза работает с 2 репликами.
EOF
}

setup() {
  ns_fresh "$NS"
  helm repo remove podinfo >/dev/null 2>&1 || true
  jump helm repo remove podinfo >/dev/null 2>&1 || true
}

_desc()     { hlm -n "$NS" history web -o json | python3 -c 'import json,sys;print(json.load(sys.stdin)[-1]["description"])'; }
_revs()     { hlm -n "$NS" history web -o json | python3 -c 'import json,sys;print(len(json.load(sys.stdin)))'; }
_replicas() { k -n "$NS" get deploy web-podinfo -o jsonpath='{.spec.replicas}'; }
# the student may work on the VM or in the jump host (./lab shell): accept either
_repo()     { local re="^podinfo[[:space:]]*${REPO_URL}"; helm repo list 2>/dev/null | grep -q "$re" || jump helm repo list 2>/dev/null | grep -q "$re"; }
_ge3()      { (( $(_revs) >= 3 )); }
_max_rep()  { hlm -n "$NS" get values web --revision 2 -o json | python3 -c 'import json,sys;print(json.load(sys.stdin).get("replicaCount"))'; }

check() {
  ck "репозиторий podinfo добавлен (helm repo list)" _repo
  ck "релиз web в статусе deployed" bash -c "helm --kube-context $CTX -n $NS status web | grep -q 'STATUS: deployed'"
  ck_eq "ревизия 2 — upgrade с replicaCount=3" 3 _max_rep
  ck "в истории ≥3 ревизий" _ge3
  ck_eq "текущая ревизия — откат на 1" "Rollback to 1" _desc
  ck_eq "deployment: 2 реплики" 2 _replicas
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Нужные команды: helm repo add, helm repo update, helm search repo podinfo.
---
Значения задаются через --set replicaCount=N, namespace — через -n $NS.
История ревизий: helm history web -n $NS
---
  helm install  web podinfo/podinfo -n $NS --set replicaCount=2
  helm upgrade  web podinfo/podinfo -n $NS --set replicaCount=3
  helm rollback web 1 -n $NS
EOF
}

solution() { cat <<EOF
helm repo add podinfo $REPO_URL && helm repo update
helm install web podinfo/podinfo -n $NS --set replicaCount=2
helm upgrade web podinfo/podinfo -n $NS --set replicaCount=3
helm history web -n $NS
helm rollback web 1 -n $NS
kubectl -n $NS get deploy
EOF
}

solve() {
  helm repo add podinfo "$REPO_URL" && helm repo update podinfo
  hlm install web podinfo/podinfo -n "$NS" --set replicaCount=2 --wait --timeout 3m
  hlm upgrade web podinfo/podinfo -n "$NS" --set replicaCount=3 --wait --timeout 3m
  hlm rollback web 1 -n "$NS" --wait --timeout 3m
}

cleanup() {
  hlm uninstall web -n "$NS" >/dev/null 2>&1 || true
  helm repo remove podinfo >/dev/null 2>&1 || true
  k delete ns "$NS" --ignore-not-found --wait=false
}
