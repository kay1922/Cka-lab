# shellcheck shell=bash
TITLE="HPA показывает <unknown>"
DOMAIN="Workloads & Scheduling"
WEIGHT=5
SUMMARY="HPA, metrics-server, resource requests"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Для deployment web настроен HorizontalPodAutoscaler web (CPU 50%, от 1 до 5 реплик),
но kubectl -n $NS get hpa показывает в колонке TARGETS <unknown>,
и автоскейлинг не работает. metrics-server в кластере исправен
(kubectl top pods работает).

Задание:
1) Устрани причину, по которой HPA не может вычислить загрузку CPU.
2) Измени HPA web: minReplicas 2. maxReplicas (5) и целевую загрузку CPU (50%)
   не меняй.

Ограничения:
- HPA и deployment не пересоздавать под другими именами.

Готово, когда: в TARGETS отображается процент (например, cpu: 0%/50%),
а у deployment web не меньше 2 Ready-реплик. Метрика появляется в течение 1–2 минут.
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" create deployment web --image="$IMG_NGINX" --port=80
  k -n "$NS" rollout status deploy/web --timeout=180s
  k -n "$NS" apply -f - <<'EOF'
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata: {name: web}
spec:
  scaleTargetRef: {apiVersion: apps/v1, kind: Deployment, name: web}
  minReplicas: 1
  maxReplicas: 5
  metrics:
  - type: Resource
    resource:
      name: cpu
      target: {type: Utilization, averageUtilization: 50}
EOF
}

_req()    { [[ -n "$(jp -n "$NS" deploy web '{.spec.template.spec.containers[0].resources.requests.cpu}')" ]]; }
_metric() { k -n "$NS" get hpa web -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}' | grep -qE '^[0-9]+$'; }

check() {
  ck "у контейнера web задан requests.cpu" _req
  ck_eq "HPA: min 2 / max 5 / target 50%" "2/5/50" \
    jp -n "$NS" hpa web '{.spec.minReplicas}/{.spec.maxReplicas}/{.spec.metrics[0].resource.target.averageUtilization}'
  ck "HPA получает метрику CPU (не <unknown>; ждём до 2 мин)" wait_for 120 _metric
  ck "у deployment ≥2 Ready-реплик" bash -c "[ \"\$(kubectl --context $CTX -n $NS get deploy web -o jsonpath='{.status.readyReplicas}')\" -ge 2 ]"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
kubectl -n $NS describe hpa web — смотри Conditions и Events.
---
HPA считает загрузку CPU в процентах от resources.requests.cpu контейнеров.
Если requests не заданы, проценты считать не от чего.
---
  kubectl -n $NS set resources deploy web --requests=cpu=50m
  kubectl -n $NS patch hpa web -p '{"spec":{"minReplicas":2}}'
Метрика появится через 1–2 минуты: kubectl -n $NS get hpa -w
EOF
}

solution() { cat <<EOF
kubectl -n $NS describe hpa web | tail -5       # missing request for cpu
kubectl -n $NS set resources deploy web --requests=cpu=50m     # любое разумное значение
kubectl -n $NS patch hpa web -p '{"spec":{"minReplicas":2}}'
kubectl -n $NS get hpa web -w                   # через ~1 мин: cpu: 0%/50%
EOF
}

solve() {
  k -n "$NS" set resources deploy web --requests=cpu=50m
  k -n "$NS" patch hpa web -p '{"spec":{"minReplicas":2}}'
  k -n "$NS" rollout status deploy/web --timeout=120s
  wait_for 150 _metric
  wait_for 60 bash -c "[ \"\$(kubectl --context $CTX -n $NS get deploy web -o jsonpath='{.status.readyReplicas}')\" -ge 2 ]"
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; }
