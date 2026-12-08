# shellcheck shell=bash
TITLE="Сервис без endpoints"
DOMAIN="Troubleshooting"
WEIGHT=5
SUMMARY="Troubleshooting сервиса: selector, порты, EndpointSlice"

task() { cat <<EOF
Терминал: kubectl (контекст kind-cka) · Namespace: $NS

Команда разработки выкатила deployment web (2 реплики nginx) и сервис web-svc,
но через сервис приложение недоступно:
  kubectl -n $NS exec client -- wget -qO- -T3 http://web-svc
зависает или возвращает ошибку.

Задание:
Исправь конфигурацию так, чтобы сервис web-svc на порту 80 направлял трафик
на обе реплики deployment web.

Ограничения:
- deployment web не удалять и не пересоздавать;
- сервис должен по-прежнему называться web-svc и слушать порт 80.

Готово, когда: у web-svc 2 готовых endpoints, а команда выше возвращает
страницу «Welcome to nginx».
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" apply -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: {name: web}
spec:
  replicas: 2
  selector: {matchLabels: {app: web-app}}
  template:
    metadata: {labels: {app: web-app, tier: frontend}}
    spec:
      containers:
      - name: nginx
        image: $IMG_NGINX
        ports: [{containerPort: 80}]
---
apiVersion: v1
kind: Service
metadata: {name: web-svc}
spec:
  selector: {app: webapp}
  ports: [{port: 80, targetPort: 8080}]
---
apiVersion: v1
kind: Pod
metadata: {name: client}
spec:
  containers:
  - {name: c, image: $IMG_BUSYBOX, command: [sleep, "1d"]}
EOF
  k -n "$NS" rollout status deploy/web --timeout=180s
  k -n "$NS" wait pod/client --for=condition=Ready --timeout=120s
}

_eps() { k -n "$NS" get endpointslice -l kubernetes.io/service-name=web-svc \
  -o jsonpath='{range .items[*].endpoints[?(@.conditions.ready==true)]}{.addresses[0]}{"\n"}{end}' | grep -c .; }

check() {
  ck_eq "у web-svc 2 готовых endpoints" 2 _eps
  ck_eq "сервис слушает порт 80" 80 jp -n "$NS" svc web-svc '{.spec.ports[0].port}'
  ck "client получает страницу nginx через web-svc" \
    bash -c "kubectl --context $CTX -n $NS exec client -- wget -qO- -T3 http://web-svc | grep -q 'Welcome to nginx'"
  ck "deployment web не пересоздан, 2 реплики Ready" \
    bash -c "[ \"\$(kubectl --context $CTX -n $NS get deploy web -o jsonpath='{.status.readyReplicas}')\" = 2 ]"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Сначала проверь, есть ли у сервиса, куда отправлять трафик:
  kubectl -n $NS get endpointslice -l kubernetes.io/service-name=web-svc
---
Сравни spec.selector сервиса с лейблами подов:
  kubectl -n $NS get svc web-svc -o wide
  kubectl -n $NS get pods --show-labels
Когда endpoints появятся, проверь, на какой порт сервис отправляет трафик
и какой порт на самом деле слушает контейнер.
---
В сервисе нужно поправить два поля: selector → app: web-app и targetPort → 80.
  kubectl -n $NS edit svc web-svc
или
  kubectl -n $NS patch svc web-svc -p '{"spec":{"selector":{"app":"web-app"},"ports":[{"port":80,"targetPort":80}]}}' 
EOF
}

solution() { cat <<EOF
kubectl -n $NS get svc web-svc -o wide            # SELECTOR app=webapp
kubectl -n $NS get pods --show-labels             # app=web-app
kubectl -n $NS patch svc web-svc -p '{"spec":{"selector":{"app":"web-app"},"ports":[{"port":80,"targetPort":80}]}}'
# или kubectl edit svc web-svc
kubectl -n $NS get endpointslice
kubectl -n $NS exec client -- wget -qO- -T3 http://web-svc
EOF
}

solve() {
  k -n "$NS" patch svc web-svc -p '{"spec":{"selector":{"app":"web-app"},"ports":[{"port":80,"targetPort":80}]}}'
  sleep 3
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; }
