# shellcheck shell=bash
TITLE="Deployment в CreateContainerConfigError"
DOMAIN="Troubleshooting"
WEIGHT=4
SUMMARY="Troubleshooting запуска пода: события, конфигурация контейнера"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Deployment api не запускается: его под не переходит в Running.

Задание:
1) Выясни, почему контейнер не может стартовать.
2) Устрани причину. Приложение должно получить переменную окружения MODE
   со значением prod.

Ограничения:
- deployment api не изменять никаким способом (edit, set env, patch, пересоздание).

Готово, когда: под api в Running, а kubectl -n $NS logs deploy/api
выводит «starting in prod mode».
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" apply -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: {name: api}
spec:
  replicas: 1
  selector: {matchLabels: {app: api}}
  template:
    metadata: {labels: {app: api}}
    spec:
      containers:
      - name: api
        image: $IMG_BUSYBOX
        command: [sh, -c, 'echo "starting in \$MODE mode"; sleep 1d']
        env:
        - name: MODE
          valueFrom:
            configMapKeyRef: {name: api-config, key: MODE}
EOF
  wait_for 120 bash -c "kubectl --context $CTX -n $NS get pods -l app=api | grep -q CreateContainerConfigError"
}

check() {
  ck_eq "ConfigMap api-config содержит MODE=prod" prod jp -n "$NS" cm api-config '{.data.MODE}'
  ck "deployment api доступен" k -n "$NS" rollout status deploy/api --timeout=60s
  ck_eq "в контейнере MODE=prod" prod k -n "$NS" exec deploy/api -- printenv MODE
  ck_eq "deployment не изменён (generation 1)" 1 jp -n "$NS" deploy api '{.metadata.generation}'
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
kubectl -n $NS describe pod -l app=api — смотри раздел Events внизу.
---
Контейнер ссылается на объект, которого нет в namespace.
Посмотри, откуда deployment берёт переменную MODE:
  kubectl -n $NS get deploy api -o yaml | grep -A5 env:
---
Создай недостающий ConfigMap api-config с ключом MODE=prod:
  kubectl -n $NS create configmap api-config --from-literal=MODE=prod
kubelet сам повторит запуск контейнера (иногда это занимает до минуты).
EOF
}

solution() { cat <<EOF
kubectl -n $NS describe pod -l app=api | tail     # configmap "api-config" not found
kubectl -n $NS create configmap api-config --from-literal=MODE=prod
kubectl -n $NS get pods -w                        # kubelet сам повторит запуск
kubectl -n $NS logs deploy/api                    # starting in prod mode
EOF
}

solve() { k -n "$NS" create configmap api-config --from-literal=MODE=prod; sleep 15; }

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; }
