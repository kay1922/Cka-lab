# shellcheck shell=bash
TITLE="Апгрейд кластера kubeadm на следующую минорную версию"
DOMAIN="Cluster Architecture"
WEIGHT=8
SUMMARY="kubeadm upgrade control plane и воркера, drain/uncordon, apt"
DISRUPTIVE=1
# Irreversible: a downgrade is not supported. After this task: ./lab reset

task() { cat <<EOF
Хосты: ssh controlplane, ssh node01 (root: sudo -i)

Кластер работает на ${K8S_VERSION}. Обнови его до последнего доступного патча ${K8S_UPGRADE_MINOR}.x.
Репозиторий apt pkgs.k8s.io для ${K8S_UPGRADE_MINOR} уже подключён на обеих нодах.

Задание:
1) controlplane: обнови kubeadm, выполни апгрейд control plane,
   затем обнови kubelet и kubectl.
2) node01: обнови kubeadm, обнови конфигурацию ноды,
   затем обнови kubelet и kubectl.

Требования:
- обновляй ноды по одной: сначала controlplane, потом node01;
- перед обновлением kubelet выведи ноду из работы, после — верни в строй;
- в конце обе ноды должны принимать нагрузку (не cordoned).

Готово, когда: kubectl get nodes показывает обе ноды Ready на ${K8S_UPGRADE_MINOR}.x,
а API-сервер (kubectl version) — на ${K8S_UPGRADE_MINOR}.x.

Внимание: апгрейд необратим. Чтобы вернуться на ${K8S_VERSION}, понадобится ./lab reset.
EOF
}

setup() {
  wait_api 120
  local v; v="$(k version -o json | python3 -c 'import json,sys;print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')"
  [[ "$v" == "${K8S_UPGRADE_MINOR}."* ]] && { echo "кластер уже на $v — нужен ./lab reset"; return 1; }
  k create ns "$NS" --dry-run=client -o yaml | k apply -f -
  local n kcfg="/boot/config-$(uname -r)"
  for n in "$CP" "$W"; do
    # kind nodes have no kernel config → kubeadm preflight SystemVerification fails.
    # Copy the host's one so the student does not need a kind-only --ignore-preflight-errors.
    if [[ -r "$kcfg" ]]; then on "$n" "mkdir -p /boot"; docker cp "$kcfg" "$n:$kcfg"; fi
    on "$n" "mkdir -p /etc/apt/keyrings &&
      curl -fsSL https://pkgs.k8s.io/core:/stable:/${K8S_UPGRADE_MINOR}/deb/Release.key -o /etc/apt/keyrings/kubernetes-apt-keyring.asc &&
      echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.asc] https://pkgs.k8s.io/core:/stable:/${K8S_UPGRADE_MINOR}/deb/ /' > /etc/apt/sources.list.d/kubernetes.list &&
      apt-get update -qq"
  done
}

_minor() { sed -E 's/^v?([0-9]+\.[0-9]+).*/v\1/'; }
_srv() { k version -o json | python3 -c 'import json,sys;print(json.load(sys.stdin)["serverVersion"]["gitVersion"])' | _minor; }
_kubelet() { k get node "$1" -o jsonpath='{.status.nodeInfo.kubeletVersion}' | _minor; }
_kubeadm() { on "$1" "kubeadm version -o short" | _minor; }
_sched() { [[ -z "$(k get node "$1" -o jsonpath='{.spec.unschedulable}')" ]]; }

check() {
  ck_eq "API-сервер на $K8S_UPGRADE_MINOR" "$K8S_UPGRADE_MINOR" _srv
  ck_eq "controller-manager/scheduler/etcd обновлены (kubeadm-config kubernetesVersion)" "$K8S_UPGRADE_MINOR" \
    bash -c "kubectl --context $CTX -n kube-system get cm kubeadm-config -o jsonpath='{.data.ClusterConfiguration}' | awk '/kubernetesVersion/{print \$2}' | sed -E 's/^v?([0-9]+\.[0-9]+).*/v\1/'"
  ck_eq "kubeadm на $CP" "$K8S_UPGRADE_MINOR" _kubeadm "$CP"
  ck_eq "kubelet на $CP" "$K8S_UPGRADE_MINOR" _kubelet "$CP"
  ck_eq "kubeadm на $W" "$K8S_UPGRADE_MINOR" _kubeadm "$W"
  ck_eq "kubelet на $W" "$K8S_UPGRADE_MINOR" _kubelet "$W"
  ck "kubectl на нодах обновлён" bash -c "docker exec $CP kubectl version --client | grep -q 'v${K8S_UPGRADE_MINOR#v}' && docker exec $W kubectl version --client | grep -q 'v${K8S_UPGRADE_MINOR#v}'"
  ck "обе ноды Ready" k wait node --all --for=condition=Ready --timeout=30s
  ck "обе ноды uncordoned" eval "_sched $CP && _sched $W"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Действуй по документации: kubernetes.io → Tasks → Administer a Cluster →
Administration with kubeadm → Upgrading kubeadm clusters.
Порядок: сначала control plane, потом воркер. Доступные версии: apt-cache madison kubeadm
---
controlplane: apt-get install kubeadm=<версия> → kubeadm upgrade plan →
  kubeadm upgrade apply v<версия> → drain → apt-get install kubelet=… kubectl=… →
  systemctl daemon-reload && systemctl restart kubelet → uncordon.
node01: apt-get install kubeadm=… → kubeadm upgrade node → drain (с терминала/controlplane) →
  kubelet, kubectl → daemon-reload, restart kubelet → uncordon.
После рестарта kubelet на controlplane API-сервер 10–20 с может отвечать ошибкой — подожди.
---
На controlplane (sudo -i), <версия> — первая строка apt-cache madison kubeadm (вида 1.37.3-1.1):
  apt-get install -y kubeadm=<версия>
  kubeadm upgrade apply v1.37.3 -y            # версия без суффикса -1.1
  kubectl drain $CP --ignore-daemonsets
  apt-get install -y kubelet=<версия> kubectl=<версия>
  systemctl daemon-reload && systemctl restart kubelet
  kubectl uncordon $CP
На node01 — то же самое, но вместо upgrade apply: kubeadm upgrade node;
drain/uncordon для $W запускай с терминала или с controlplane.
EOF
}

solution() { cat <<EOF
# --- control plane ---
ssh controlplane
sudo -i
apt-cache madison kubeadm | head -3                # возьми последний ${K8S_UPGRADE_MINOR}.x-1.1
VER=\$(apt-cache madison kubeadm | awk 'NR==1{print \$3}')   # напр. 1.37.3-1.1
apt-get install -y kubeadm=\$VER
kubeadm version
kubeadm upgrade plan
kubeadm upgrade apply v\${VER%-*} -y
kubectl drain $CP --ignore-daemonsets
apt-get install -y kubelet=\$VER kubectl=\$VER
systemctl daemon-reload && systemctl restart kubelet
kubectl uncordon $CP
exit; exit                                       # из sudo -i и из ssh
# --- worker ---
kubectl drain $W --ignore-daemonsets --delete-emptydir-data
ssh node01
sudo -i
VER=\$(apt-cache madison kubeadm | awk 'NR==1{print \$3}')
apt-get install -y kubeadm=\$VER
kubeadm upgrade node
apt-get install -y kubelet=\$VER kubectl=\$VER
systemctl daemon-reload && systemctl restart kubelet
exit; exit                                       # из sudo -i и из ssh
kubectl uncordon $W
kubectl get nodes
EOF
}

solve() {
  local ver
  ver="$(oncp "apt-cache madison kubeadm | awk 'NR==1{print \$3}'")"
  echo "target: $ver"
  oncp "DEBIAN_FRONTEND=noninteractive apt-get install -y -q -o Dpkg::Options::=--force-confold kubeadm=$ver && kubeadm upgrade apply v${ver%-*} -y"
  k drain "$CP" --ignore-daemonsets --delete-emptydir-data --timeout=180s || true
  oncp "DEBIAN_FRONTEND=noninteractive apt-get install -y -q -o Dpkg::Options::=--force-confold kubelet=$ver kubectl=$ver && systemctl daemon-reload && systemctl restart kubelet"
  k uncordon "$CP"
  k wait node "$CP" --for=condition=Ready --timeout=180s
  # static pods restart with the new kubelet; RBAC answers Forbidden for a few seconds
  wait_for 180 bash -c "[ \"\$(kubectl --context $CTX auth can-i list pods -A)\" = yes ]"
  sleep 10
  k drain "$W" --ignore-daemonsets --delete-emptydir-data --timeout=180s || true
  onw "DEBIAN_FRONTEND=noninteractive apt-get install -y -q -o Dpkg::Options::=--force-confold kubeadm=$ver && kubeadm upgrade node &&
       DEBIAN_FRONTEND=noninteractive apt-get install -y -q -o Dpkg::Options::=--force-confold kubelet=$ver kubectl=$ver && systemctl daemon-reload && systemctl restart kubelet"
  k uncordon "$W"
  k wait node --all --for=condition=Ready --timeout=180s
}

cleanup() {
  # nothing to undo safely: a downgrade is not supported → ./lab reset
  k uncordon "$CP" >/dev/null 2>&1 || true
  k uncordon "$W" >/dev/null 2>&1 || true
  k delete ns "$NS" --ignore-not-found --wait=false
}
