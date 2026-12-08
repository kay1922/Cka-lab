# shellcheck shell=bash
TITLE="Миграция Ingress → Gateway API"
DOMAIN="Services & Networking"
WEIGHT=7
SUMMARY="Gateway API: Gateway, HTTPRoute, TLS; миграция с Ingress"

GC=lab-gateway

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Приложение web опубликовано через Ingress web:
  - host web.example.com, TLS с сертификатом из секрета web-tls;
  - путь / (Prefix) → service web, порт 80.
Команда переходит на Gateway API. В кластере уже есть GatewayClass $GC.

Задание:
1) Создай Gateway web-gateway в $NS (gatewayClassName: $GC) со слушателем:
   name https, protocol HTTPS, port 443, hostname web.example.com,
   TLS в режиме Terminate с сертификатом из секрета web-tls.
2) Создай HTTPRoute web-route в $NS, привязанный к web-gateway:
   hostname web.example.com, правило PathPrefix / → service web, порт 80.
3) После создания Gateway и HTTPRoute удали Ingress web.

Примечание: контроллера Gateway API в кластере нет, поэтому статус
Accepted/Programmed у объектов не появится — проверяется только их spec.
EOF
}

setup() {
  ns_fresh "$NS"
  k apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata: {name: $GC}
spec:
  controllerName: lab.example.com/gateway-controller-stub
EOF
  k -n "$NS" create deployment web --image="$IMG_NGINX" --port=80
  k -n "$NS" expose deployment web --port=80
  local tmp; tmp="$(mktemp -d)"
  openssl req -x509 -nodes -newkey rsa:2048 -days 365 -subj "/CN=web.example.com" \
    -addext "subjectAltName=DNS:web.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.crt" 2>/dev/null
  k -n "$NS" create secret tls web-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
  rm -rf "$tmp"
  k -n "$NS" apply -f - <<'EOF'
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata: {name: web}
spec:
  ingressClassName: nginx
  tls:
  - hosts: [web.example.com]
    secretName: web-tls
  rules:
  - host: web.example.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service: {name: web, port: {number: 80}}
EOF
}

_gw() { jp -n "$NS" gateway web-gateway "$1"; }
_rt() { jp -n "$NS" httproute web-route "$1"; }
_no_ingress() { ! k -n "$NS" get ingress web; }
_tls_mode() { local m; m="$(_gw '{.spec.listeners[0].tls.mode}')"; [[ -z "$m" || "$m" == Terminate ]]; }

check() {
  ck_eq "Gateway web-gateway: gatewayClassName $GC" "$GC" _gw '{.spec.gatewayClassName}'
  ck_eq "listener: https / HTTPS / 443" "https/HTTPS/443" _gw '{.spec.listeners[0].name}/{.spec.listeners[0].protocol}/{.spec.listeners[0].port}'
  ck_eq "listener hostname web.example.com" web.example.com _gw '{.spec.listeners[0].hostname}'
  ck "TLS mode Terminate" _tls_mode
  ck_eq "certificateRefs → secret web-tls" web-tls _gw '{.spec.listeners[0].tls.certificateRefs[0].name}'
  ck_eq "HTTPRoute web-route → parentRef web-gateway" web-gateway _rt '{.spec.parentRefs[0].name}'
  ck_eq "HTTPRoute hostname web.example.com" web.example.com _rt '{.spec.hostnames[0]}'
  ck_eq "match PathPrefix /" "PathPrefix /" _rt '{.spec.rules[0].matches[0].path.type} {.spec.rules[0].matches[0].path.value}'
  ck_eq "backendRef web:80" "web:80" _rt '{.spec.rules[0].backendRefs[0].name}:{.spec.rules[0].backendRefs[0].port}'
  ck "Ingress web удалён" _no_ingress
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Все нужные данные есть в исходном Ingress:
  kubectl -n $NS get ingress web -o yaml
Документация: kubernetes.io/docs/concepts/services-networking/gateway/
и gateway-api.sigs.k8s.io (раздел HTTPS / TLS).
---
  kubectl explain gateway.spec.listeners.tls
  kubectl explain httproute.spec.rules
Сертификат подключается в listeners[].tls.certificateRefs (kind: Secret).
HTTPRoute привязывается к Gateway через spec.parentRefs.
---
Gateway:
  spec:
    gatewayClassName: $GC
    listeners:
    - name: https
      protocol: HTTPS
      port: 443
      hostname: web.example.com
      tls:
        mode: Terminate
        certificateRefs: [{kind: Secret, name: web-tls}]
HTTPRoute:
  spec:
    parentRefs: [{name: web-gateway}]
    hostnames: [web.example.com]
    rules:
    - matches: [{path: {type: PathPrefix, value: /}}]
      backendRefs: [{name: web, port: 80}]
Потом: kubectl -n $NS delete ingress web
EOF
}

solution() { cat <<EOF
kubectl -n $NS get ingress web -o yaml
cat <<'YAML' | kubectl apply -f -
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: web-gateway
  namespace: $NS
spec:
  gatewayClassName: $GC
  listeners:
  - name: https
    protocol: HTTPS
    port: 443
    hostname: web.example.com
    tls:
      mode: Terminate
      certificateRefs:
      - kind: Secret
        name: web-tls
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: web-route
  namespace: $NS
spec:
  parentRefs:
  - name: web-gateway
  hostnames:
  - web.example.com
  rules:
  - matches:
    - path:
        type: PathPrefix
        value: /
    backendRefs:
    - name: web
      port: 80
YAML
kubectl -n $NS delete ingress web
EOF
}

solve() {
  k -n "$NS" apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: {name: web-gateway}
spec:
  gatewayClassName: $GC
  listeners:
  - name: https
    protocol: HTTPS
    port: 443
    hostname: web.example.com
    tls:
      mode: Terminate
      certificateRefs: [{kind: Secret, name: web-tls}]
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: web-route}
spec:
  parentRefs: [{name: web-gateway}]
  hostnames: [web.example.com]
  rules:
  - matches: [{path: {type: PathPrefix, value: /}}]
    backendRefs: [{name: web, port: 80}]
EOF
  k -n "$NS" delete ingress web
}

cleanup() {
  k delete ns "$NS" --ignore-not-found --wait=false
  k delete gatewayclass "$GC" --ignore-not-found
}
