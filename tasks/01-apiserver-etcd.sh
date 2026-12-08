# shellcheck shell=bash
TITLE="kube-apiserver не стартует"
DOMAIN="Troubleshooting"
WEIGHT=8
SUMMARY="Troubleshooting control plane: static pod kube-apiserver, логи контейнеров на ноде"
DISRUPTIVE=1

MF=/etc/kubernetes/manifests/kube-apiserver.yaml
BK=/root/lab-backup/kube-apiserver.yaml

task() { cat <<EOF
Хост: ssh controlplane (root: sudo -i)

Утром дежурный инженер «немного поправил конфигурацию» control plane,
и с тех пор kubectl не может подключиться к кластеру:
  kubectl get nodes   → connection refused / timeout

Задание:
1) Выясни, почему не работает kube-apiserver.
2) Исправь конфигурацию так, чтобы API-сервер снова стабильно работал.

Ограничения:
- кластер не пересоздавать, kubeadm init/reset не запускать;
- исправлять исходную конфигурацию, а не обходить проблему;
- резервные копии манифестов (если делаешь) не класть в /etc/kubernetes/manifests.

Готово, когда: kubectl get nodes работает, под kube-apiserver Ready.
EOF
}

setup() {
  wait_api 120
  k create ns "$NS"
  oncp "mkdir -p /root/lab-backup && grep -q -- '--etcd-servers=https://127.0.0.1:2379' $MF && cp $MF $BK"
  oncp "sed -i 's#--etcd-servers=https://127.0.0.1:2379#--etcd-servers=https://127.0.0.1:2380#' $MF"
  # wait until the broken apiserver replaced the healthy one
  wait_for 180 bash -c "! kubectl --context $CTX get --raw=/readyz --request-timeout=3s"
}

check() {
  ck "API-сервер отвечает (/readyz)" api_ok
  ck "в манифесте --etcd-servers указывает на клиентский порт 2379" \
    oncp "grep -q -- '--etcd-servers=https://127.0.0.1:2379' $MF"
  ck "под kube-apiserver Ready" \
    k -n kube-system wait pod -l component=kube-apiserver --for=condition=Ready --timeout=20s
  ck "в /etc/kubernetes/manifests нет лишних файлов (бэкапы храним снаружи)" \
    oncp "[ \$(ls /etc/kubernetes/manifests | wc -l) -eq 4 ]"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
kubectl не работает, поэтому диагностируй на самой ноде controlplane:
какие контейнеры control plane запущены и почему kube-apiserver падает.
  crictl ps -a | grep kube-apiserver
  crictl logs <CONTAINER-ID>
Логи упавших контейнеров также лежат в /var/log/pods/kube-system_kube-apiserver-*/.
---
В логах kube-apiserver — ошибка подключения к etcd.
Сравни адрес etcd во флагах /etc/kubernetes/manifests/kube-apiserver.yaml с тем,
на каком порту etcd принимает клиентов (флаг --listen-client-urls в etcd.yaml).
---
Флаг --etcd-servers указывает на порт 2380 — это peer-порт etcd. Клиентский порт — 2379.
Исправь значение в kube-apiserver.yaml и сохрани файл: kubelet пересоздаст static pod сам.
Подожди 30–60 с (watch crictl ps) и проверь kubectl get nodes.
EOF
}

solution() { cat <<'EOF'
ssh controlplane
sudo -i
crictl ps -a | grep kube-apiserver            # контейнер перезапускается
crictl logs $(crictl ps -a --name kube-apiserver -q | head -1) 2>&1 | tail
#   ... dial tcp 127.0.0.1:2380 ... / transport: authentication handshake failed
grep etcd-servers /etc/kubernetes/manifests/kube-apiserver.yaml
cp /etc/kubernetes/manifests/kube-apiserver.yaml /root/kube-apiserver.yaml.bak   # бэкап — ВНЕ manifests!
sed -i 's#127.0.0.1:2380#127.0.0.1:2379#' /etc/kubernetes/manifests/kube-apiserver.yaml
# kubelet сам перезапустит static pod; подожди 30-60 с
watch crictl ps --name kube-apiserver
kubectl get nodes
EOF
}

solve() {
  oncp "sed -i 's#--etcd-servers=https://127.0.0.1:2380#--etcd-servers=https://127.0.0.1:2379#' $MF"
  wait_api 240
}

cleanup() {
  if oncp "grep -q -- '--etcd-servers=https://127.0.0.1:2380' $MF"; then
    oncp "[ -f $BK ] && cp $BK $MF || sed -i 's#127.0.0.1:2380#127.0.0.1:2379#' $MF"
  fi
  wait_api 240
  k delete ns "$NS" --ignore-not-found --wait=false
}
