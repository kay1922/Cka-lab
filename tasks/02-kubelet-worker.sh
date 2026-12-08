# shellcheck shell=bash
TITLE="Нода node01 в NotReady"
DOMAIN="Troubleshooting"
WEIGHT=7
SUMMARY="Troubleshooting ноды: kubelet, systemd, journalctl, конфигурация kubelet"
DISRUPTIVE=1

KCFG=/var/lib/kubelet/config.yaml
BK=/root/lab-backup/kubelet-config.yaml

task() { cat <<EOF
Хост: ssh node01 (root: sudo -i)

После планового обслуживания нода $W (node01) перешла в NotReady,
новые поды на неё не планируются.

Задание:
1) Выясни, почему нода перестала отчитываться в кластер.
2) Устрани причину и верни ноду в Ready.

Ограничения:
- исправление должно пережить перезапуск kubelet и перезагрузку ноды
  (правь конфигурацию, а не запускай kubelet вручную);
- сервис kubelet должен остаться включённым в автозагрузку (systemd).

Готово, когда: kubectl get nodes показывает $W в Ready.
EOF
}

setup() {
  k create ns "$NS"
  onw "mkdir -p /root/lab-backup && grep -q 'clientCAFile: /etc/kubernetes/pki/ca.crt' $KCFG && cp $KCFG $BK"
  onw "sed -i 's#clientCAFile: /etc/kubernetes/pki/ca.crt#clientCAFile: /etc/kubernetes/pki/client-ca.crt#' $KCFG && systemctl restart kubelet"
  wait_for 180 bash -c "[ \"\$(kubectl --context $CTX get node $W -o jsonpath='{.status.conditions[?(@.type==\"Ready\")].status}')\" != True ]"
}

check() {
  ck "нода $W в Ready" k wait node "$W" --for=condition=Ready --timeout=60s
  ck "clientCAFile = /etc/kubernetes/pki/ca.crt" \
    onw "grep -q 'clientCAFile: /etc/kubernetes/pki/ca.crt' $KCFG"
  ck "kubelet active и enabled" onw "systemctl is-active -q kubelet && systemctl is-enabled -q kubelet"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Нода в NotReady чаще всего значит, что kubelet на ней не работает.
На node01 (sudo -i): systemctl status kubelet
---
Посмотри, почему kubelet не стартует:
  journalctl -u kubelet --no-pager | tail -30
Он падает из-за файла, путь к которому указан в его конфигурации.
Конфиг kubelet: /var/lib/kubelet/config.yaml (флаги — /etc/systemd/system/kubelet.service.d/).
---
Параметр authentication.x509.clientCAFile указывает на несуществующий файл.
Верни путь к CA кластера: /etc/kubernetes/pki/ca.crt, затем
  systemctl restart kubelet && systemctl status kubelet
EOF
}

solution() { cat <<'EOF'
ssh node01
sudo -i
systemctl status kubelet                       # activating (auto-restart)
journalctl -u kubelet --no-pager | tail -20
#   ... unable to load client CA file /etc/kubernetes/pki/client-ca.crt: no such file
grep -n clientCAFile /var/lib/kubelet/config.yaml
sed -i 's#/etc/kubernetes/pki/client-ca.crt#/etc/kubernetes/pki/ca.crt#' /var/lib/kubelet/config.yaml
systemctl restart kubelet && systemctl status kubelet
exit; exit                                       # из sudo -i и из ssh
kubectl get nodes -w
EOF
}

solve() {
  onw "sed -i 's#/etc/kubernetes/pki/client-ca.crt#/etc/kubernetes/pki/ca.crt#' $KCFG && systemctl restart kubelet"
  k wait node "$W" --for=condition=Ready --timeout=120s
}

cleanup() {
  if ! onw "grep -q 'clientCAFile: /etc/kubernetes/pki/ca.crt' $KCFG"; then
    onw "[ -f $BK ] && cp $BK $KCFG || sed -i 's#clientCAFile: .*#clientCAFile: /etc/kubernetes/pki/ca.crt#' $KCFG"
  fi
  onw "systemctl is-active -q kubelet || systemctl restart kubelet"
  k wait node "$W" --for=condition=Ready --timeout=120s
  k delete ns "$NS" --ignore-not-found --wait=false
}
