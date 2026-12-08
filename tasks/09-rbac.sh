# shellcheck shell=bash
TITLE="RBAC для ServiceAccount"
DOMAIN="Cluster Architecture"
WEIGHT=5
SUMMARY="ServiceAccount, Role, RoleBinding, kubectl auth can-i"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

CI-системе нужен доступ для выкатки приложений в namespace $NS — и только туда.

Задание:
1) Создай ServiceAccount app-deployer.
2) Создай Role deploy-manager ровно с двумя правилами:
   - ресурс deployments (API group apps), verbs: get, list, create, update, delete;
   - ресурс pods (core API group), verbs: get, list.
3) Создай RoleBinding app-deployer-binding, который выдаёт роль deploy-manager
   сервисному аккаунту app-deployer.
4) Проверь права через kubectl auth can-i от имени этого ServiceAccount.

Готово, когда app-deployer:
  - может создавать и удалять deployments в $NS и читать список подов в $NS;
  - не может удалять поды и читать secrets;
  - не может создавать deployments в других namespace.
EOF
}

setup() { ns_fresh "$NS"; }

SA_USER() { echo "system:serviceaccount:$NS:app-deployer"; }
_can()    { [[ "$(k auth can-i "$@" --as="$(SA_USER)" 2>/dev/null)" == yes ]]; }
_cannot() { ! _can "$@"; }

check() {
  ck "ServiceAccount app-deployer" k -n "$NS" get sa app-deployer
  ck "Role deploy-manager" k -n "$NS" get role deploy-manager
  ck_eq "RoleBinding app-deployer-binding → Role deploy-manager" "Role/deploy-manager" \
    jp -n "$NS" rolebinding app-deployer-binding '{.roleRef.kind}/{.roleRef.name}'
  ck_eq "субъект RoleBinding — SA app-deployer" "ServiceAccount/app-deployer/$NS" \
    jp -n "$NS" rolebinding app-deployer-binding '{.subjects[0].kind}/{.subjects[0].name}/{.subjects[0].namespace}'
  ck "can-i create deployments.apps → yes" _can create deployments.apps -n "$NS"
  ck "can-i delete deployments.apps → yes" _can delete deployments.apps -n "$NS"
  ck "can-i list pods → yes" _can list pods -n "$NS"
  ck "can-i delete pods → no" _cannot delete pods -n "$NS"
  ck "can-i get secrets → no" _cannot get secrets -n "$NS"
  ck "can-i create deployments в default → no" _cannot create deployments.apps -n default
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Всё можно сделать императивно: kubectl create serviceaccount / role / rolebinding.
Смотри примеры в --help каждой команды.
---
kubectl create role --verb=… --resource=… создаёт одно правило для всех перечисленных ресурсов.
Чтобы получить два правила с разными verbs, сгенерируй YAML (--dry-run=client -o yaml)
и допиши второе правило. Проверка:
  kubectl auth can-i create deployments -n $NS --as=system:serviceaccount:$NS:app-deployer
---
rules:
- apiGroups: ["apps"]
  resources: ["deployments"]
  verbs: ["get","list","create","update","delete"]
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get","list"]
  kubectl -n $NS create rolebinding app-deployer-binding --role=deploy-manager --serviceaccount=$NS:app-deployer
EOF
}

solution() { cat <<EOF
kubectl -n $NS create sa app-deployer
kubectl -n $NS create role deploy-manager \\
  --verb=get,list,create,update,delete --resource=deployments.apps \\
  --dry-run=client -o yaml > role.yaml
cat >> role.yaml <<'YAML'
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get", "list"]
YAML
kubectl apply -f role.yaml
kubectl -n $NS create rolebinding app-deployer-binding --role=deploy-manager --serviceaccount=$NS:app-deployer
kubectl auth can-i create deployments -n $NS --as=system:serviceaccount:$NS:app-deployer   # yes
kubectl auth can-i delete pods       -n $NS --as=system:serviceaccount:$NS:app-deployer   # no
EOF
}

solve() {
  k -n "$NS" create sa app-deployer
  k -n "$NS" apply -f - <<EOF
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata: {name: deploy-manager}
rules:
- apiGroups: [apps]
  resources: [deployments]
  verbs: [get, list, create, update, delete]
- apiGroups: [""]
  resources: [pods]
  verbs: [get, list]
EOF
  k -n "$NS" create rolebinding app-deployer-binding --role=deploy-manager --serviceaccount="$NS:app-deployer"
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; }
