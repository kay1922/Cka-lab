# shellcheck shell=bash
TITLE="Поды не резолвят сервисы по имени"
DOMAIN="Troubleshooting"
WEIGHT=5
SUMMARY="Troubleshooting разрешения имён внутри кластера"
DISRUPTIVE=1

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Пользователи жалуются, что приложения перестали находить друг друга по имени.
Пример: под client не может обратиться к сервису api:
  kubectl -n $NS exec client -- wget -qO- -T3 http://api   → bad address 'api'
При этом запрос на ClusterIP сервиса api проходит.

Задание:
Найди и устрани причину на уровне кластера.

Ограничения:
- под client и сервис api не изменять;
- не прописывать адреса в /etc/hosts и не менять dnsPolicy/dnsConfig подов.

Готово, когда: команда выше возвращает страницу nginx, а имя
api.$NS.svc.cluster.local разрешается из пода client.
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" create deployment api --image="$IMG_NGINX"
  k -n "$NS" expose deployment api --port=80
  k -n "$NS" run client --image="$IMG_BUSYBOX" --command -- sleep 1d
  k -n "$NS" rollout status deploy/api --timeout=180s
  k -n "$NS" wait pod/client --for=condition=Ready --timeout=120s
  k -n kube-system scale deploy coredns --replicas=0
  k -n kube-system wait pod -l k8s-app=kube-dns --for=delete --timeout=120s || true
}

check() {
  ck "coredns: есть Ready-реплики" \
    bash -c "[ \"\$(kubectl --context $CTX -n kube-system get deploy coredns -o jsonpath='{.status.readyReplicas}')\" -ge 1 ]"
  ck "у сервиса kube-dns есть endpoints" \
    bash -c "kubectl --context $CTX -n kube-system get endpointslice -l kubernetes.io/service-name=kube-dns -o jsonpath='{.items[*].endpoints[*].addresses}' | grep -q ."
  ck "client резолвит api.$NS.svc.cluster.local" \
    k -n "$NS" exec client -- nslookup "api.$NS.svc.cluster.local"
  ck "client получает ответ по http://api" \
    bash -c "kubectl --context $CTX -n $NS exec client -- wget -qO- -T3 http://api | grep -q nginx"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Посмотри, какой DNS-сервер использует под:
  kubectl -n $NS exec client -- cat /etc/resolv.conf
Какому сервису в кластере принадлежит этот IP?
---
Это сервис kube-dns в kube-system. Проверь, есть ли у него endpoints
и сколько подов DNS-сервера работает:
  kubectl -n kube-system get svc,endpointslice,deploy
---
Deployment coredns отмасштабирован до 0 реплик. Верни реплики:
  kubectl -n kube-system scale deploy coredns --replicas=2
  kubectl -n kube-system rollout status deploy coredns
EOF
}

solution() { cat <<EOF
kubectl -n $NS exec client -- cat /etc/resolv.conf     # nameserver 10.96.0.10
kubectl -n kube-system get svc kube-dns
kubectl -n kube-system get endpointslice -l kubernetes.io/service-name=kube-dns   # пусто
kubectl -n kube-system get deploy coredns              # 0/0
kubectl -n kube-system scale deploy coredns --replicas=2
kubectl -n kube-system rollout status deploy coredns
kubectl -n $NS exec client -- wget -qO- -T3 http://api
EOF
}

solve() {
  k -n kube-system scale deploy coredns --replicas=2
  k -n kube-system rollout status deploy/coredns --timeout=120s
  sleep 5
}

cleanup() {
  k -n kube-system scale deploy coredns --replicas=2
  k -n kube-system rollout status deploy/coredns --timeout=120s || true
  k delete ns "$NS" --ignore-not-found --wait=false
}
