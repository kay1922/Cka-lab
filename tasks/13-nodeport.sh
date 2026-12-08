# shellcheck shell=bash
TITLE="Сервис NodePort"
DOMAIN="Services & Networking"
WEIGHT=4
SUMMARY="Service типа NodePort, доступ снаружи кластера"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

В $NS работает deployment web (2 реплики nginx, порт 80). Его нужно открыть
для доступа снаружи кластера через порт на нодах.

Задание:
Создай сервис web-nodeport типа NodePort для deployment web:
  - port 80, targetPort 80
  - nodePort 30080

Готово, когда: curl http://<INTERNAL-IP ноды node01>:30080 возвращает страницу nginx
(INTERNAL-IP: kubectl get node $W -o wide).
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" create deployment web --image="$IMG_NGINX" --replicas=2 --port=80
  k -n "$NS" rollout status deploy/web --timeout=180s
}

_wip() { docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$W"; }
_curl() { curl -s -m 5 "http://$(_wip):30080" | grep -q 'Welcome to nginx'; }

check() {
  ck_eq "тип NodePort" NodePort jp -n "$NS" svc web-nodeport '{.spec.type}'
  ck_eq "port 80 → targetPort 80, nodePort 30080" "80/80/30080" \
    jp -n "$NS" svc web-nodeport '{.spec.ports[0].port}/{.spec.ports[0].targetPort}/{.spec.ports[0].nodePort}'
  ck "у сервиса есть endpoints" bash -c "kubectl --context $CTX -n $NS get endpointslice -l kubernetes.io/service-name=web-nodeport -o jsonpath='{.items[*].endpoints[*].addresses}' | grep -q ."
  ck "curl на $W:30080 (InternalIP) получает nginx" _curl
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
kubectl expose умеет создавать сервис с --type=NodePort, но конкретный nodePort не задаёт.
---
Сгенерируй YAML и допиши nodePort вручную:
  kubectl -n $NS expose deploy web --name=web-nodeport --type=NodePort --port=80 --dry-run=client -o yaml > np.yaml
Или создай сервис и поправь его через kubectl edit.
---
В np.yaml:
  ports:
  - port: 80
    targetPort: 80
    nodePort: 30080
  kubectl apply -f np.yaml
  curl http://<INTERNAL-IP node01>:30080
EOF
}

solution() { cat <<EOF
kubectl -n $NS expose deploy web --name=web-nodeport --type=NodePort --port=80 --target-port=80 \\
  --dry-run=client -o yaml > np.yaml
# в spec.ports[0] добавь:  nodePort: 30080
kubectl apply -f np.yaml
kubectl -n $NS get svc web-nodeport
curl http://\$(kubectl get node $W -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}'):30080
EOF
}

solve() {
  k -n "$NS" apply -f - <<EOF
apiVersion: v1
kind: Service
metadata: {name: web-nodeport}
spec:
  type: NodePort
  selector: {app: web}
  ports: [{port: 80, targetPort: 80, nodePort: 30080}]
EOF
  sleep 3
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; }
