# shellcheck shell=bash
TITLE="Поды не стартуют: ImagePullBackOff"
DOMAIN="Troubleshooting"
WEIGHT=4
SUMMARY="Troubleshooting запуска подов: события, статусы контейнеров, образы"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Поды deployment shop (2 реплики) не запускаются.
Согласованный с командой образ приложения — $IMG_NGINX.

Задание:
1) Выясни, почему поды не стартуют.
2) Исправь deployment shop так, чтобы обе реплики работали на согласованном образе.

Ограничения:
- deployment shop не удалять и не пересоздавать.

Готово, когда: kubectl -n $NS get deploy shop показывает 2/2 READY.
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" create deployment shop --image="${IMG_NGINX/alpine/alpline}" --replicas=2
  wait_for 120 bash -c "kubectl --context $CTX -n $NS get pods | grep -qE 'ErrImagePull|ImagePullBackOff'"
  k -n "$NS" get deploy shop -o jsonpath='{.metadata.uid}' >"$STATE/t23-uid"
}

_same_uid() { [[ "$(jp -n "$NS" deploy shop '{.metadata.uid}')" == "$(cat "$STATE/t23-uid" 2>/dev/null)" ]]; }

check() {
  ck_eq "образ $IMG_NGINX" "$IMG_NGINX" jp -n "$NS" deploy shop '{.spec.template.spec.containers[0].image}'
  ck "2 реплики Ready" k -n "$NS" rollout status deploy/shop --timeout=90s
  ck "deployment не пересоздан" _same_uid
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
  kubectl -n $NS get pods
  kubectl -n $NS describe pod -l app=shop     # раздел Events
---
Kubelet не может скачать образ. Сравни имя образа в deployment с согласованным —
посимвольно: kubectl -n $NS get deploy shop -o jsonpath='{..image}'
---
  kubectl -n $NS set image deploy/shop *=$IMG_NGINX
  kubectl -n $NS rollout status deploy shop
EOF
}

solution() { cat <<EOF
kubectl -n $NS get pods                          # ImagePullBackOff
kubectl -n $NS describe pod -l app=shop | grep -A3 Events
#   Failed to pull image "${IMG_NGINX/alpine/alpline}": ... not found
kubectl -n $NS set image deploy/shop *=$IMG_NGINX
kubectl -n $NS rollout status deploy shop
EOF
}

solve() {
  k -n "$NS" set image deploy/shop "*=$IMG_NGINX"
  k -n "$NS" rollout status deploy/shop --timeout=180s
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; rm -f "$STATE/t23-uid"; }
