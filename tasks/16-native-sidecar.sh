# shellcheck shell=bash
TITLE="Native sidecar для логов"
DOMAIN="Workloads & Scheduling"
WEIGHT=5
SUMMARY="Многоконтейнерные поды: native sidecar, emptyDir"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Deployment logger (контейнер app) пишет лог в файл /var/log/app/app.log
в своей файловой системе. Лог нужно отдавать в stdout отдельным контейнером.

Задание:
Измени deployment logger:
  1) добавь том logs типа emptyDir и смонтируй его в /var/log/app контейнера app;
  2) добавь native sidecar-контейнер:
     - имя log-shipper, образ $IMG_BUSYBOX;
     - объявлен как init-контейнер с restartPolicy: Always;
     - команда: tail -F /var/log/app/app.log
     - монтирует тот же том logs в /var/log/app.

Готово, когда: под logger в Running (2/2), а
  kubectl -n $NS logs deploy/logger -c log-shipper
показывает строки лога «... tick».
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" apply -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: {name: logger}
spec:
  replicas: 1
  selector: {matchLabels: {app: logger}}
  template:
    metadata: {labels: {app: logger}}
    spec:
      terminationGracePeriodSeconds: 5
      containers:
      - name: app
        image: $IMG_BUSYBOX
        command: [sh, -c, 'mkdir -p /var/log/app; while true; do echo "\$(date) tick" >> /var/log/app/app.log; sleep 2; done']
EOF
  k -n "$NS" rollout status deploy/logger --timeout=180s
}

_ic()  { jp -n "$NS" deploy logger "{.spec.template.spec.initContainers[?(@.name==\"log-shipper\")]$1}"; }
_app() { jp -n "$NS" deploy logger "{.spec.template.spec.containers[?(@.name==\"app\")]$1}"; }
_vol_is_emptydir() {
  local v; v="$(_ic '.volumeMounts[?(@.mountPath=="/var/log/app")].name')"
  [[ -n "$v" ]] && [[ "$v" == "$(_app '.volumeMounts[?(@.mountPath=="/var/log/app")].name')" ]] \
    && k -n "$NS" get deploy logger -o jsonpath="{.spec.template.spec.volumes[?(@.name==\"$v\")].emptyDir}" | grep -q '{'
}
# newest pod that is not being deleted
_pod()   { k -n "$NS" get pod -l app=logger -o json | python3 -c '
import json,sys; ps=[p for p in json.load(sys.stdin)["items"] if not p["metadata"].get("deletionTimestamp")]
ps.sort(key=lambda p:p["metadata"]["creationTimestamp"]); print(ps[-1]["metadata"]["name"] if ps else "")'; }
_logs()  { k -n "$NS" logs "$(_pod)" -c log-shipper --tail=5 | grep -q tick; }
_ready() { [[ "$(k -n "$NS" get pod "$(_pod)" -o jsonpath='{.status.containerStatuses[0].ready}{.status.initContainerStatuses[0].ready}')" == truetrue ]]; }
_cmd()   { k -n "$NS" get deploy logger -o json | python3 -c '
import json,sys; d=json.load(sys.stdin)
c=[c for c in d["spec"]["template"]["spec"].get("initContainers",[]) if c["name"]=="log-shipper"][0]
print(" ".join(c.get("command",[])+c.get("args",[])))' | grep -qE '(^|[ ;])tail -F /var/log/app/app.log'; }

check() {
  ck_eq "initContainer log-shipper с restartPolicy Always" Always _ic '.restartPolicy'
  ck "команда log-shipper: tail -F /var/log/app/app.log" _cmd
  ck "app и log-shipper монтируют один emptyDir в /var/log/app" _vol_is_emptydir
  ck "rollout завершён" k -n "$NS" rollout status deploy/logger --timeout=60s
  ck "под: app и sidecar Ready" _ready
  ck "logs -c log-shipper показывает строки лога" _logs
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Документация: kubernetes.io → Concepts → Workloads → Pods → Sidecar Containers.
Native sidecar — это init-контейнер особого вида.
---
В spec.template.spec понадобятся:
  - volumes: том logs с emptyDir: {}
  - initContainers: контейнер с restartPolicy: Always (он работает всё время жизни пода)
  - volumeMounts с одним и тем же томом в обоих контейнерах
---
      initContainers:
      - name: log-shipper
        image: $IMG_BUSYBOX
        restartPolicy: Always
        command: ["tail", "-F", "/var/log/app/app.log"]
        volumeMounts: [{name: logs, mountPath: /var/log/app}]
      containers:
      - name: app
        …
        volumeMounts: [{name: logs, mountPath: /var/log/app}]
      volumes:
      - {name: logs, emptyDir: {}}
EOF
}

solution() { cat <<EOF
kubectl -n $NS edit deploy logger
# spec.template.spec:
#   initContainers:
#   - name: log-shipper
#     image: $IMG_BUSYBOX
#     restartPolicy: Always
#     command: ["tail", "-F", "/var/log/app/app.log"]
#     volumeMounts:
#     - name: logs
#       mountPath: /var/log/app
#   containers:
#   - name: app
#     ...
#     volumeMounts:
#     - name: logs
#       mountPath: /var/log/app
#   volumes:
#   - name: logs
#     emptyDir: {}
kubectl -n $NS rollout status deploy logger
kubectl -n $NS logs deploy/logger -c log-shipper
EOF
}

solve() {
  k -n "$NS" patch deploy logger --type=strategic -p "$(cat <<EOF
{"spec":{"template":{"spec":{
  "initContainers":[{"name":"log-shipper","image":"$IMG_BUSYBOX","restartPolicy":"Always",
     "command":["tail","-F","/var/log/app/app.log"],
     "volumeMounts":[{"name":"logs","mountPath":"/var/log/app"}]}],
  "containers":[{"name":"app","volumeMounts":[{"name":"logs","mountPath":"/var/log/app"}]}],
  "volumes":[{"name":"logs","emptyDir":{}}]}}}}
EOF
)"
  k -n "$NS" rollout status deploy/logger --timeout=180s
  sleep 6
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; }
