# shellcheck shell=bash
TITLE="NetworkPolicy: доступ к backend только от frontend"
DOMAIN="Services & Networking"
WEIGHT=6
SUMMARY="NetworkPolicy: podSelector, ingress, порты; проверка реальным трафиком"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

В namespace $NS работают поды:
  - backend   (app=backend, nginx на порту 80; сервис backend:80)
  - frontend  (app=frontend)
  - other     (app=other)
Сейчас к backend может обратиться любой под.

Задание:
Создай NetworkPolicy backend-allow-frontend в $NS, которая:
  1) применяется только к подам app=backend;
  2) разрешает входящий трафик к ним только от подов app=frontend того же namespace
     и только на TCP-порт 80;
  3) запрещает весь остальной входящий трафик к backend.
Исходящий трафик не ограничивай.

Готово, когда:
  kubectl -n $NS exec frontend -- wget -qO- -T3 http://backend   → страница nginx
  kubectl -n $NS exec other    -- wget -qO- -T3 http://backend   → timeout
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" run backend --image="$IMG_NGINX" --labels=app=backend --port=80
  k -n "$NS" expose pod backend --port=80
  k -n "$NS" run frontend --image="$IMG_BUSYBOX" --labels=app=frontend --command -- sleep 1d
  k -n "$NS" run other --image="$IMG_BUSYBOX" --labels=app=other --command -- sleep 1d
  k -n "$NS" wait pod --all --for=condition=Ready --timeout=180s
}

_get()  { k -n "$NS" exec "$1" -- wget -qO- -T3 http://backend | grep -q nginx; }
_deny() { ! _get "$1"; }

check() {
  ck "NetworkPolicy backend-allow-frontend существует" k -n "$NS" get netpol backend-allow-frontend
  ck_eq "podSelector app=backend" backend jp -n "$NS" netpol backend-allow-frontend '{.spec.podSelector.matchLabels.app}'
  ck "policyTypes содержит Ingress" bash -c "kubectl --context $CTX -n $NS get netpol backend-allow-frontend -o jsonpath='{.spec.policyTypes}' | grep -q Ingress"
  ck_eq "разрешён только TCP 80" "TCP/80" jp -n "$NS" netpol backend-allow-frontend '{.spec.ingress[0].ports[0].protocol}/{.spec.ingress[0].ports[0].port}'
  ck "frontend → backend:80 — проходит" _get frontend
  ck "other → backend:80 — блокируется" _deny other
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Документация: kubernetes.io → Concepts → Services, Load Balancing, and Networking →
Network Policies (там есть готовый пример).
---
spec.podSelector выбирает поды, к которым применяется политика; policyTypes: [Ingress].
Кому разрешён доступ, задаётся в ingress[].from[].podSelector, порты — в ingress[].ports.
---
spec:
  podSelector:
    matchLabels: {app: backend}
  policyTypes: [Ingress]
  ingress:
  - from:
    - podSelector:
        matchLabels: {app: frontend}
    ports:
    - {protocol: TCP, port: 80}
EOF
}

solution() { cat <<EOF
cat <<'YAML' | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: backend-allow-frontend
  namespace: $NS
spec:
  podSelector:
    matchLabels:
      app: backend
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          app: frontend
    ports:
    - protocol: TCP
      port: 80
YAML
kubectl -n $NS exec frontend -- wget -qO- -T3 http://backend   # ok
kubectl -n $NS exec other    -- wget -qO- -T3 http://backend   # timeout
EOF
}

solve() {
  k apply -f - <<EOF
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: backend-allow-frontend, namespace: $NS}
spec:
  podSelector: {matchLabels: {app: backend}}
  policyTypes: [Ingress]
  ingress:
  - from:
    - podSelector: {matchLabels: {app: frontend}}
    ports: [{protocol: TCP, port: 80}]
EOF
  sleep 5
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; }
