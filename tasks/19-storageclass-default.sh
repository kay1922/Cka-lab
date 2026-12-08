# shellcheck shell=bash
TITLE="StorageClass fast по умолчанию"
DOMAIN="Storage"
WEIGHT=4
SUMMARY="StorageClass: параметры и default StorageClass"

ANN='storageclass\.kubernetes\.io/is-default-class'

task() { cat <<EOF
Терминал: kubectl

Задание:
1) Создай StorageClass fast:
   - provisioner: kubernetes.io/no-provisioner
   - volumeBindingMode: WaitForFirstConsumer
   - reclaimPolicy: Retain
   - allowVolumeExpansion: true
2) Сделай fast StorageClass по умолчанию.

Ограничения:
- в кластере должен остаться ровно один default StorageClass — fast;
- существующий StorageClass standard не удалять.

Готово, когда: kubectl get sc показывает (default) только у fast.
EOF
}

setup() {
  k create ns "$NS" --dry-run=client -o yaml | k apply -f -
  k delete sc fast --ignore-not-found
  k annotate sc standard storageclass.kubernetes.io/is-default-class=true --overwrite
}

_defaults() {
  k get sc -o jsonpath="{range .items[*]}{.metadata.name} {.metadata.annotations.$ANN}{\"\n\"}{end}" | awk '$2=="true"{print $1}' | paste -sd,
}

check() {
  ck_eq "fast: provisioner kubernetes.io/no-provisioner" kubernetes.io/no-provisioner jp sc fast '{.provisioner}'
  ck_eq "fast: WaitForFirstConsumer" WaitForFirstConsumer jp sc fast '{.volumeBindingMode}'
  ck_eq "fast: reclaimPolicy Retain" Retain jp sc fast '{.reclaimPolicy}'
  ck_eq "fast: allowVolumeExpansion true" true jp sc fast '{.allowVolumeExpansion}'
  ck_eq "default только fast" fast _defaults
  ck "StorageClass standard не удалён" k get sc standard
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Документация: kubernetes.io → Concepts → Storage → Storage Classes;
Tasks → Administer a Cluster → Change the default StorageClass.
---
Default StorageClass определяется аннотацией storageclass.kubernetes.io/is-default-class.
Сейчас default — standard (kubectl get sc), а default должен быть ровно один.
---
metadata:
  name: fast
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: kubernetes.io/no-provisioner
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Retain
allowVolumeExpansion: true

  kubectl annotate sc standard storageclass.kubernetes.io/is-default-class=false --overwrite
EOF
}

solution() { cat <<'EOF'
cat <<'YAML' | kubectl apply -f -
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: fast
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: kubernetes.io/no-provisioner
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Retain
allowVolumeExpansion: true
YAML
kubectl annotate sc standard storageclass.kubernetes.io/is-default-class=false --overwrite
kubectl get sc
EOF
}

solve() {
  k apply -f - <<'EOF'
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: fast
  annotations: {storageclass.kubernetes.io/is-default-class: "true"}
provisioner: kubernetes.io/no-provisioner
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Retain
allowVolumeExpansion: true
EOF
  k annotate sc standard storageclass.kubernetes.io/is-default-class=false --overwrite
}

cleanup() {
  k delete sc fast --ignore-not-found
  k annotate sc standard storageclass.kubernetes.io/is-default-class=true --overwrite
  k delete ns "$NS" --ignore-not-found --wait=false
}
