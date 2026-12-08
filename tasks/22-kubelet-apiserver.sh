# shellcheck shell=bash
TITLE="node01 потеряла связь с API-сервером"
DOMAIN="Troubleshooting"
WEIGHT=7
SUMMARY="Troubleshooting ноды: kubelet, его kubeconfig, связь с API-сервером"
DISRUPTIVE=1

KCONF=/etc/kubernetes/kubelet.conf
BK=/root/lab-backup/kubelet.conf

task() { cat <<EOF
Хост: ssh node01 (root: sudo -i)

После миграции сетевых настроек нода $W (node01) перешла в NotReady.
Сервис kubelet на ней при этом запущен.

Задание:
1) Выясни, почему kubelet на node01 не может отчитаться в кластер.
2) Исправь конфигурацию, чтобы нода вернулась в Ready.

Ограничения:
- ноду не переподключать к кластеру (kubeadm reset/join не использовать);
- исправление должно пережить перезапуск kubelet.

Готово, когда: kubectl get nodes показывает $W в Ready.
EOF
}

setup() {
  k create ns "$NS" --dry-run=client -o yaml | k apply -f -
  onw "mkdir -p /root/lab-backup && grep -q 'server: https://$CP:6443' $KCONF && cp $KCONF $BK"
  onw "sed -i 's#server: https://$CP:6443#server: https://$CP:6444#' $KCONF && systemctl restart kubelet"
  wait_for 180 bash -c "[ \"\$(kubectl --context $CTX get node $W -o jsonpath='{.status.conditions[?(@.type==\"Ready\")].status}')\" != True ]"
}

check() {
  ck "нода $W в Ready" k wait node "$W" --for=condition=Ready --timeout=60s
  ck "kubelet.conf указывает на API-сервер :6443" onw "grep -qE 'server: https://[^ ]+:6443\$' $KCONF"
  ck "kubelet active и enabled" onw "systemctl is-active -q kubelet && systemctl is-enabled -q kubelet"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
kubelet запущен, но нода NotReady — значит, он не может достучаться до API-сервера.
На node01 (sudo -i):
  journalctl -u kubelet --no-pager | tail -30
---
В логе — ошибки подключения к API-серверу (connection refused). Адрес сервера kubelet
берёт из своего kubeconfig: флаг --kubeconfig в /etc/systemd/system/kubelet.service.d/10-kubeadm.conf
→ /etc/kubernetes/kubelet.conf. Сравни адрес там с реальным (kubectl cluster-info, kubeadm-config).
---
В /etc/kubernetes/kubelet.conf поле clusters[].cluster.server указывает на порт 6444.
API-сервер слушает 6443:
  sed -i 's#:6444#:6443#' /etc/kubernetes/kubelet.conf
  systemctl restart kubelet
EOF
}

solution() { cat <<EOF
ssh node01
sudo -i
systemctl status kubelet                        # active (running)
journalctl -u kubelet --no-pager | tail -20
#   ... dial tcp ...:6444: connect: connection refused
grep -- --kubeconfig /etc/systemd/system/kubelet.service.d/*.conf
grep server: /etc/kubernetes/kubelet.conf       # https://$CP:6444
sed -i 's#:6444#:6443#' /etc/kubernetes/kubelet.conf
systemctl restart kubelet
exit; exit                                       # из sudo -i и из ssh
kubectl get nodes -w
EOF
}

solve() {
  onw "sed -i 's#:6444#:6443#' $KCONF && systemctl restart kubelet"
  k wait node "$W" --for=condition=Ready --timeout=120s
}

cleanup() {
  if ! onw "grep -q 'server: https://$CP:6443' $KCONF"; then
    onw "[ -f $BK ] && cp $BK $KCONF || sed -i 's#server: https://.*#server: https://$CP:6443#' $KCONF"
    onw "systemctl restart kubelet"
  fi
  onw "systemctl is-active -q kubelet || systemctl restart kubelet"
  k wait node "$W" --for=condition=Ready --timeout=120s
  k delete ns "$NS" --ignore-not-found --wait=false
}
