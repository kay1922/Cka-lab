# shellcheck shell=bash
TITLE="Backup и restore etcd"
DOMAIN="Cluster Architecture"
WEIGHT=7
SUMMARY="etcdctl snapshot save, etcdutl snapshot restore, static pod etcd"
DISRUPTIVE=1

EMF=/etc/kubernetes/manifests/etcd.yaml
EBK=/root/lab-backup/etcd.yaml

task() { cat <<EOF
Хост: ssh controlplane (root: sudo -i)

На controlplane установлены etcdctl и etcdutl той же версии, что и etcd.
etcd слушает https://127.0.0.1:2379; сертификаты: /etc/kubernetes/pki/etcd/
(ca.crt, server.crt, server.key).

Задание:
1) Сделай снимок (snapshot) etcd и сохрани его в /opt/etcd-backup.db.
2) Удали ConfigMap marker в namespace $NS — это имитация потери данных после бэкапа.
3) Восстанови данные из /opt/etcd-backup.db в новую директорию /var/lib/etcd-restore.
4) Переключи etcd (static pod) на работу с /var/lib/etcd-restore.

Ограничения:
- резервные копии манифестов (если делаешь) не класть в /etc/kubernetes/manifests.

Готово, когда: кластер работает (kubectl get nodes), etcd использует данные
из /var/lib/etcd-restore, а ConfigMap marker в $NS снова на месте.
EOF
}

# read the static pod manifest itself (the mirror pod may lag behind)
# after a restore the apiserver watch cache is newer than etcd: restart control plane components
_restart_cp() {
  oncp "crictl ps -q --name 'kube-apiserver|kube-controller-manager|kube-scheduler' | xargs -r crictl stop >/dev/null"
  sleep 15; wait_api 600
  local c
  for c in kube-controller-manager kube-scheduler; do
    wait_for 300 k -n kube-system wait pod -l component=$c --for=condition=Ready --timeout=10s
  done
}
_etcd_hostpath() { oncp "cat $EMF" | k create --dry-run=client -f - -o jsonpath='{.spec.volumes[?(@.name=="etcd-data")].hostPath.path}'; }
_etcd_running()  { oncp "crictl ps --name '^etcd\$' --state Running -q | grep -q ." && k -n kube-system wait pod "etcd-$CP" --for=condition=Ready --timeout=60s; }

setup() {
  wait_api 120
  oncp "grep -q 'path: /var/lib/etcd\$' $EMF" || { echo "etcd уже не на /var/lib/etcd — сначала ./lab clean 7"; return 1; }
  local ev
  ev="$(oncp "grep -oE 'etcd:[0-9.]+' $EMF | cut -d: -f2")"
  echo "etcd version: $ev"
  oncp "if ! etcdctl version 2>/dev/null | grep -q 'etcdctl version: $ev'; then
          cd /tmp && curl -fsSL https://github.com/etcd-io/etcd/releases/download/v$ev/etcd-v$ev-linux-amd64.tar.gz | tar xz &&
          install -m755 etcd-v$ev-linux-amd64/etcdctl etcd-v$ev-linux-amd64/etcdutl /usr/local/bin/ && rm -rf etcd-v$ev-linux-amd64; fi
        etcdctl version && etcdutl version"
  oncp "rm -f /opt/etcd-backup.db; rm -rf /var/lib/etcd-restore; mkdir -p /root/lab-backup; cp $EMF $EBK"
  ns_fresh "$NS"
  k -n "$NS" create configmap marker --from-literal=created="$(date -Is)" --dry-run=client -o yaml | k apply -f -
}

check() {
  ck "/opt/etcd-backup.db — валидный snapshot" oncp "etcdutl snapshot status /opt/etcd-backup.db"
  ck_eq "etcd-data смонтирован из /var/lib/etcd-restore" /var/lib/etcd-restore _etcd_hostpath
  ck "в /var/lib/etcd-restore лежат данные etcd" oncp "test -d /var/lib/etcd-restore/member/snap"
  ck "etcd запущен и Ready" _etcd_running
  ck "API-сервер отвечает" wait_api 60
  ck "ConfigMap marker восстановлен" k -n "$NS" get cm marker
  ck "в /etc/kubernetes/manifests нет лишних файлов" oncp "[ \$(ls /etc/kubernetes/manifests | wc -l) -eq 4 ]"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Документация: kubernetes.io → Tasks → Administer a Cluster →
Operating etcd clusters for Kubernetes (разделы Backing up и Restoring).
Адрес etcd и пути к сертификатам смотри во флагах /etc/kubernetes/manifests/etcd.yaml.
---
Снимок: etcdctl snapshot save с флагами --endpoints, --cacert, --cert, --key.
Восстановление выполняется офлайн над файлом:
  etcdutl snapshot restore <файл> --data-dir <новая директория>
Затем в etcd.yaml поменяй hostPath тома etcd-data. mountPath и --data-dir можно не трогать.
---
  etcdctl --endpoints=https://127.0.0.1:2379 --cacert=/etc/kubernetes/pki/etcd/ca.crt \
    --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key \
    snapshot save /opt/etcd-backup.db
  kubectl -n $NS delete cm marker
  etcdutl snapshot restore /opt/etcd-backup.db --data-dir /var/lib/etcd-restore
  vim /etc/kubernetes/manifests/etcd.yaml   # volumes → etcd-data → hostPath.path: /var/lib/etcd-restore
После перезапуска etcd перезапусти kube-apiserver, controller-manager и scheduler,
чтобы сбросить их кэш:
  crictl ps -q --name 'kube-apiserver|kube-controller-manager|kube-scheduler' | xargs crictl stop
Подожди 1–3 минуты.
EOF
}

solution() { cat <<EOF
./lab ssh cp
export ETCDCTL_API=3
etcdctl --endpoints=https://127.0.0.1:2379 \\
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \\
  --cert=/etc/kubernetes/pki/etcd/server.crt \\
  --key=/etc/kubernetes/pki/etcd/server.key \\
  snapshot save /opt/etcd-backup.db
etcdutl snapshot status /opt/etcd-backup.db -w table

kubectl -n $NS delete cm marker

etcdutl snapshot restore /opt/etcd-backup.db --data-dir /var/lib/etcd-restore
cp /etc/kubernetes/manifests/etcd.yaml /root/etcd.yaml.bak
vim /etc/kubernetes/manifests/etcd.yaml
#   volumes:
#   - hostPath:
#       path: /var/lib/etcd-restore     # было /var/lib/etcd
#     name: etcd-data
# подожди, пока kubelet пересоздаст etcd (crictl ps --name etcd)
watch crictl ps
# перезапусти компоненты control plane, чтобы сбросить их кэш (рекомендация документации k8s)
crictl ps -q --name 'kube-apiserver|kube-controller-manager|kube-scheduler' | xargs crictl stop
kubectl get nodes                      # подожди, пока API ответит
kubectl -n $NS get cm marker
EOF
}

solve() {
  oncp "etcdctl --endpoints=https://127.0.0.1:2379 --cacert=/etc/kubernetes/pki/etcd/ca.crt \
        --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key \
        snapshot save /opt/etcd-backup.db"
  k -n "$NS" delete cm marker
  oncp "etcdutl snapshot restore /opt/etcd-backup.db --data-dir /var/lib/etcd-restore"
  oncp "sed -i 's#path: /var/lib/etcd\$#path: /var/lib/etcd-restore#' $EMF"
  sleep 20
  wait_api 600
  wait_for 180 _etcd_running
  _restart_cp
  wait_for 180 k -n "$NS" get cm marker
}

cleanup() {
  # Move the (possibly restored) data back to /var/lib/etcd so the task can be repeated.
  if oncp "grep -q 'path: /var/lib/etcd-restore' $EMF"; then
    oncp "mkdir -p /root/lab-backup/off && mv $EMF /root/lab-backup/off/etcd.yaml"
    oncp "for i in \$(seq 60); do crictl ps --name '^etcd\$' -q | grep -q . || break; sleep 2; done"
    oncp "rm -rf /var/lib/etcd && mv /var/lib/etcd-restore /var/lib/etcd"
    oncp "if [ -f $EBK ]; then cp $EBK $EMF; else sed 's#path: /var/lib/etcd-restore#path: /var/lib/etcd#' /root/lab-backup/off/etcd.yaml > $EMF; fi"
    sleep 20
    wait_api 600      # kubelet back-off for the apiserver can reach 5 min after repeated restarts
    _restart_cp
  fi
  wait_api 600
  oncp "rm -f /opt/etcd-backup.db; rm -rf /var/lib/etcd-restore"
  k delete ns "$NS" --ignore-not-found --wait=false
}
