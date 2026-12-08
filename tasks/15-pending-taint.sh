# shellcheck shell=bash
TITLE="Pod в Pending: nodeSelector и taint"
DOMAIN="Workloads & Scheduling"
WEIGHT=5
SUMMARY="Планирование: nodeSelector, taints и tolerations"
DISRUPTIVE=1   # taints the worker: other new pods stay Pending until cleanup

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Под ml-job для ML-нагрузки должен работать на выделенной ноде node01 ($W),
но висит в Pending.

Задание:
Добейся, чтобы под ml-job запустился (Running) на ноде $W.

Ограничения:
- taint на $W не снимать и не менять: нода остаётся выделенной под ML;
- nodeSelector пода ml-job не менять и не удалять;
- под должен по-прежнему называться ml-job и находиться в $NS.
EOF
}

setup() {
  ns_fresh "$NS"
  k label node "$W" disktype- >/dev/null 2>&1 || true
  k taint node "$W" dedicated=ml:NoSchedule --overwrite
  k -n "$NS" apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata: {name: ml-job}
spec:
  nodeSelector: {disktype: ssd}
  containers:
  - {name: job, image: $IMG_BUSYBOX, command: [sleep, "1d"]}
EOF
  sleep 5
}

_taint() { k get node "$W" -o jsonpath='{range .spec.taints[*]}{.key}={.value}:{.effect}{"\n"}{end}' | grep -qx 'dedicated=ml:NoSchedule'; }
_tol()   { k -n "$NS" get pod ml-job -o jsonpath='{.spec.tolerations[*].key}' | grep -qw dedicated; }

check() {
  ck_eq "ml-job Running" Running jp -n "$NS" pod ml-job '{.status.phase}'
  ck_eq "ml-job на $W" "$W" jp -n "$NS" pod ml-job '{.spec.nodeName}'
  ck "taint dedicated=ml:NoSchedule на месте" _taint
  ck_eq "nodeSelector не изменён (disktype=ssd)" ssd jp -n "$NS" pod ml-job '{.spec.nodeSelector.disktype}'
  ck_eq "на $W лейбл disktype=ssd" ssd jp node "$W" '{.metadata.labels.disktype}'
  ck "у пода toleration dedicated" _tol
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
kubectl -n $NS describe pod ml-job — в Events (FailedScheduling) перечислены причины.
---
Причин две: nodeSelector пода не совпадает ни с одной нодой, а на $W есть taint,
который под не переносит. Посмотри:
  kubectl get node $W --show-labels
  kubectl describe node $W | grep -i taint
Первое исправляется на стороне ноды, второе — на стороне пода.
---
  kubectl label node $W disktype=ssd
Добавь поду toleration:
  tolerations:
  - {key: dedicated, operator: Equal, value: ml, effect: NoSchedule}
Например: kubectl -n $NS get pod ml-job -o yaml > ml.yaml → правка →
kubectl replace --force -f ml.yaml
EOF
}

solution() { cat <<EOF
kubectl -n $NS describe pod ml-job | tail -5
#  0/2 nodes are available: 1 node(s) didn't match Pod's node affinity/selector,
#  1 node(s) had untolerated taint {dedicated: ml} ...
kubectl describe node $W | grep -i taint
kubectl label node $W disktype=ssd
kubectl -n $NS get pod ml-job -o yaml > ml-job.yaml
# в spec добавь:
#   tolerations:
#   - key: dedicated
#     operator: Equal
#     value: ml
#     effect: NoSchedule
kubectl replace --force -f ml-job.yaml
kubectl -n $NS get pod ml-job -o wide
EOF
}

solve() {
  k label node "$W" disktype=ssd --overwrite
  k -n "$NS" get pod ml-job -o json | python3 -c '
import json,sys; p=json.load(sys.stdin)
p["spec"].setdefault("tolerations",[]).append({"key":"dedicated","operator":"Equal","value":"ml","effect":"NoSchedule"})
for f in ("status",): p.pop(f,None)
for f in ("resourceVersion","uid","creationTimestamp","managedFields"): p["metadata"].pop(f,None)
p["spec"].pop("nodeName",None)
print(json.dumps(p))' | k replace --force -f -
  k -n "$NS" wait pod ml-job --for=condition=Ready --timeout=120s
}

cleanup() {
  k taint node "$W" dedicated- >/dev/null 2>&1 || true
  k label node "$W" disktype- >/dev/null 2>&1 || true
  k delete ns "$NS" --ignore-not-found --wait=false
}
