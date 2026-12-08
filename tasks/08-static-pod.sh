# shellcheck shell=bash
TITLE="Static pod на воркере"
DOMAIN="Cluster Architecture"
WEIGHT=4
SUMMARY="Static pod, конфигурация kubelet"

task() { cat <<EOF
Хост: ssh node01 (root: sudo -i)

Задание:
Создай на ноде node01 ($W) static pod со следующими параметрами:
  - имя пода: static-web
  - namespace: $NS
  - контейнер: образ $IMG_NGINX, containerPort 80

Требования:
- под должен управляться kubelet ноды node01 напрямую, а не через API-сервер
  (kubectl run/create/apply для самого пода не подходят);
- манифест положи в каталог static pods, который настроен у kubelet этой ноды.

Готово, когда: kubectl -n $NS get pods показывает static-web-$W в Running.
EOF
}

setup() {
  ns_fresh "$NS"
  onw "grep -l 'static-web' /etc/kubernetes/manifests/* 2>/dev/null | xargs -r rm -f"
}

check() {
  ck "под static-web-$W Running в $NS" \
    bash -c "[ \"\$(kubectl --context $CTX -n $NS get pod static-web-$W -o jsonpath='{.status.phase}')\" = Running ]"
  ck_eq "образ $IMG_NGINX" "$IMG_NGINX" jp -n "$NS" pod "static-web-$W" '{.spec.containers[0].image}'
  ck_eq "это mirror pod (владелец — Node $W)" "Node/$W" \
    jp -n "$NS" pod "static-web-$W" '{.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}'
  ck "манифест лежит в staticPodPath воркера" onw "grep -l 'static-web' /etc/kubernetes/manifests/*.yaml"
  ck_eq "containerPort 80" 80 jp -n "$NS" pod "static-web-$W" '{.spec.containers[0].ports[0].containerPort}'
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Где kubelet на node01 ищет static pods? На ноде (sudo -i):
  grep staticPodPath /var/lib/kubelet/config.yaml
---
Static pod — обычный манифест Pod, положенный в этот каталог. Сгенерируй его на терминале:
  kubectl run static-web -n $NS --image=$IMG_NGINX --port=80 --dry-run=client -o yaml
---
Сохрани манифест на node01 как /etc/kubernetes/manifests/static-web.yaml.
kubelet создаст под сам. В кластере он появится как mirror pod static-web-$W:
  kubectl -n $NS get pods -o wide
EOF
}

solution() { cat <<EOF
kubectl run static-web -n $NS --image=$IMG_NGINX --port=80 --dry-run=client -o yaml > static-web.yaml
ssh node01
sudo -i
grep staticPodPath /var/lib/kubelet/config.yaml        # /etc/kubernetes/manifests
cat > /etc/kubernetes/manifests/static-web.yaml <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: static-web
  namespace: $NS
spec:
  containers:
  - name: static-web
    image: $IMG_NGINX
    ports:
    - containerPort: 80
YAML
exit; exit                                       # из sudo -i и из ssh
kubectl -n $NS get pod -o wide                         # static-web-$W
EOF
}

solve() {
  k run static-web -n "$NS" --image="$IMG_NGINX" --port=80 --dry-run=client -o yaml \
    | onw "cat > /etc/kubernetes/manifests/static-web.yaml"
  wait_for 120 bash -c "[ \"\$(kubectl --context $CTX -n $NS get pod static-web-$W -o jsonpath='{.status.phase}')\" = Running ]"
}

cleanup() {
  onw "grep -l 'static-web' /etc/kubernetes/manifests/* 2>/dev/null | xargs -r rm -f"
  k delete ns "$NS" --ignore-not-found --wait=false
}
