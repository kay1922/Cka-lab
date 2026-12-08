# shellcheck shell=bash
TITLE="ClusterRole для мониторинга"
DOMAIN="Cluster Architecture"
WEIGHT=5
SUMMARY="ClusterRole, ClusterRoleBinding, ServiceAccount, кластерные ресурсы"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Агенту мониторинга нужен доступ на чтение подов во всех namespace и нод кластера.

Задание:
1) Создай ServiceAccount pod-reader-sa в namespace $NS.
2) Создай ClusterRole pod-reader:
   - pods: get, list, watch
   - nodes: get, list
3) Создай ClusterRoleBinding pod-reader-binding, который выдаёт ClusterRole pod-reader
   сервисному аккаунту pod-reader-sa из $NS.

Готово, когда pod-reader-sa:
  - может читать и отслеживать (watch) поды в любом namespace и читать список нод;
  - не может удалять поды и читать secrets.
EOF
}

setup() {
  ns_fresh "$NS"
  k delete clusterrolebinding pod-reader-binding --ignore-not-found
  k delete clusterrole pod-reader --ignore-not-found
}

_as()     { echo "system:serviceaccount:$NS:pod-reader-sa"; }
_can()    { [[ "$(k auth can-i "$@" --as="$(_as)" 2>/dev/null)" == yes ]]; }
_cannot() { ! _can "$@"; }

check() {
  ck "ServiceAccount pod-reader-sa в $NS" k -n "$NS" get sa pod-reader-sa
  ck "ClusterRole pod-reader" k get clusterrole pod-reader
  ck_eq "ClusterRoleBinding → ClusterRole pod-reader, субъект SA $NS/pod-reader-sa" \
    "ClusterRole/pod-reader ServiceAccount/$NS/pod-reader-sa" \
    jp clusterrolebinding pod-reader-binding '{.roleRef.kind}/{.roleRef.name} {.subjects[0].kind}/{.subjects[0].namespace}/{.subjects[0].name}'
  ck "can-i list pods -A → yes" _can list pods -A
  ck "can-i watch pods -n kube-system → yes" _can watch pods -n kube-system
  ck "can-i list nodes → yes" _can list nodes
  ck "can-i delete pods → no" _cannot delete pods -n "$NS"
  ck "can-i get secrets → no" _cannot get secrets -A
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Нужны кластерные объекты: kubectl create clusterrole / clusterrolebinding — смотри --help.
Проверка: kubectl auth can-i list pods -A --as=system:serviceaccount:$NS:pod-reader-sa
---
Role и RoleBinding действуют в одном namespace, а nodes — вообще не namespaced ресурс,
поэтому нужны ClusterRole и ClusterRoleBinding. У pods и nodes разные verbs —
это два правила (сгенерируй YAML и допиши второе).
---
rules:
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get","list","watch"]
- apiGroups: [""]
  resources: ["nodes"]
  verbs: ["get","list"]
  kubectl create clusterrolebinding pod-reader-binding --clusterrole=pod-reader --serviceaccount=$NS:pod-reader-sa
EOF
}

solution() { cat <<EOF
kubectl -n $NS create sa pod-reader-sa
cat <<'YAML' | kubectl apply -f -
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: pod-reader
rules:
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get", "list", "watch"]
- apiGroups: [""]
  resources: ["nodes"]
  verbs: ["get", "list"]
YAML
kubectl create clusterrolebinding pod-reader-binding --clusterrole=pod-reader --serviceaccount=$NS:pod-reader-sa
kubectl auth can-i list pods -A --as=system:serviceaccount:$NS:pod-reader-sa     # yes
kubectl auth can-i delete pods  --as=system:serviceaccount:$NS:pod-reader-sa     # no
EOF
}

solve() {
  k -n "$NS" create sa pod-reader-sa
  k apply -f - <<'EOF'
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata: {name: pod-reader}
rules:
- {apiGroups: [""], resources: [pods], verbs: [get, list, watch]}
- {apiGroups: [""], resources: [nodes], verbs: [get, list]}
EOF
  k create clusterrolebinding pod-reader-binding --clusterrole=pod-reader --serviceaccount="$NS:pod-reader-sa"
}

cleanup() {
  k delete clusterrolebinding pod-reader-binding --ignore-not-found
  k delete clusterrole pod-reader --ignore-not-found
  k delete ns "$NS" --ignore-not-found --wait=false
}
