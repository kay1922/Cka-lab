# shellcheck shell=bash
TITLE="Ingress: маршрутизация по путям"
DOMAIN="Services & Networking"
WEIGHT=5
SUMMARY="Ingress: host, пути, pathType, ingressClassName, бэкенды-сервисы"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

В $NS работают два приложения: сервисы app1 и app2 (ClusterIP, порт 80).
В кластере есть IngressClass nginx.

Задание:
Создай Ingress lab-ingress в $NS:
  - ingressClassName: nginx
  - host: apps.example.com
  - путь /app1 (pathType Prefix) → service app1, порт 80
  - путь /app2 (pathType Prefix) → service app2, порт 80

Примечание: самого ingress-контроллера в кластере нет, поэтому ADDRESS у Ingress
не появится — проверяется spec объекта.
EOF
}

setup() {
  ns_fresh "$NS"
  k apply -f - <<'EOF'
apiVersion: networking.k8s.io/v1
kind: IngressClass
metadata: {name: nginx}
spec: {controller: k8s.io/ingress-nginx}
EOF
  local a
  for a in app1 app2; do
    k -n "$NS" create deployment "$a" --image="$IMG_NGINX" --port=80
    k -n "$NS" expose deployment "$a" --port=80
  done
}

_rules() {
  k -n "$NS" get ingress lab-ingress -o json | python3 -c '
import json,sys; i=json.load(sys.stdin)["spec"]; out=[]
for r in i.get("rules",[]):
    for p in r.get("http",{}).get("paths",[]):
        s=p["backend"].get("service",{})
        out.append("%s%s %s %s:%s" % (r.get("host",""), p.get("path",""), p.get("pathType",""), s.get("name"), s.get("port",{}).get("number")))
print(";".join(sorted(out)))'
}

check() {
  ck "Ingress lab-ingress существует" k -n "$NS" get ingress lab-ingress
  ck_eq "ingressClassName nginx" nginx jp -n "$NS" ingress lab-ingress '{.spec.ingressClassName}'
  ck_eq "apps.example.com/app1 Prefix → app1:80, /app2 Prefix → app2:80" \
    "apps.example.com/app1 Prefix app1:80;apps.example.com/app2 Prefix app2:80" _rules
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Документация: kubernetes.io → Concepts → Services, Load Balancing, and Networking → Ingress.
Или императивно: kubectl create ingress --help (есть примеры с несколькими путями).
---
Одно правило (rules[]) с host и двумя путями в http.paths[]; у каждого пути — pathType
и backend.service (name, port.number). Класс задаётся в spec.ingressClassName.
---
  kubectl -n $NS create ingress lab-ingress --class=nginx \\
    --rule="apps.example.com/app1*=app1:80" \\
    --rule="apps.example.com/app2*=app2:80"
Звёздочка в конце пути даёт pathType Prefix (без неё — Exact).
EOF
}

solution() { cat <<EOF
kubectl -n $NS create ingress lab-ingress --class=nginx \\
  --rule="apps.example.com/app1*=app1:80" \\
  --rule="apps.example.com/app2*=app2:80"
kubectl -n $NS get ingress lab-ingress -o yaml
# то же в YAML:
# spec:
#   ingressClassName: nginx
#   rules:
#   - host: apps.example.com
#     http:
#       paths:
#       - {path: /app1, pathType: Prefix, backend: {service: {name: app1, port: {number: 80}}}}
#       - {path: /app2, pathType: Prefix, backend: {service: {name: app2, port: {number: 80}}}}
EOF
}

solve() {
  k -n "$NS" create ingress lab-ingress --class=nginx \
    --rule="apps.example.com/app1*=app1:80" --rule="apps.example.com/app2*=app2:80"
}

cleanup() {
  k delete ns "$NS" --ignore-not-found --wait=false
  k delete ingressclass nginx --ignore-not-found
}
