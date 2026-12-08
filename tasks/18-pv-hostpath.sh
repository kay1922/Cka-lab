# shellcheck shell=bash
TITLE="PV hostPath, PVC и под"
DOMAIN="Storage"
WEIGHT=6
SUMMARY="PersistentVolume hostPath с nodeAffinity, PVC, монтирование в под"

task() { cat <<EOF
Терминал: kubectl · Хост для проверки: ssh node01 · Namespace: $NS

Приложению нужно хранилище на локальном диске ноды node01.

Задание:
1) Создай PersistentVolume data-pv:
   - ёмкость 1Gi, accessMode ReadWriteOnce, storageClassName manual;
   - persistentVolumeReclaimPolicy Retain;
   - hostPath /mnt/data;
   - том доступен только на ноде $W (nodeAffinity по kubernetes.io/hostname).
2) Создай PersistentVolumeClaim data-pvc в $NS: 500Mi, ReadWriteOnce, storageClassName manual.
3) Создай под data-pod в $NS: образ $IMG_BUSYBOX, data-pvc смонтирован в /data,
   команда:  sh -c 'echo cka-lab > /data/hello.txt && sleep 1d'

Готово, когда: data-pv и data-pvc в статусе Bound, data-pod Running на $W,
а на ноде node01 файл /mnt/data/hello.txt содержит cka-lab.
EOF
}

setup() {
  ns_fresh "$NS"
  k delete pv data-pv --ignore-not-found --wait=true --timeout=60s
  onw "rm -rf /mnt/data"
}

check() {
  ck_eq "data-pv: 1Gi / RWO / manual / Retain" "1Gi/ReadWriteOnce/manual/Retain" \
    jp pv data-pv '{.spec.capacity.storage}/{.spec.accessModes[0]}/{.spec.storageClassName}/{.spec.persistentVolumeReclaimPolicy}'
  ck_eq "data-pv: hostPath /mnt/data" /mnt/data jp pv data-pv '{.spec.hostPath.path}'
  ck_eq "data-pv: nodeAffinity на $W" "$W" jp pv data-pv '{.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}'
  ck_eq "data-pv Bound к $NS/data-pvc" "Bound $NS/data-pvc" jp pv data-pv '{.status.phase} {.spec.claimRef.namespace}/{.spec.claimRef.name}'
  ck_eq "data-pvc: 500Mi запрошено, Bound" "500Mi Bound" jp -n "$NS" pvc data-pvc '{.spec.resources.requests.storage} {.status.phase}'
  ck_eq "data-pod Running на $W" "Running $W" jp -n "$NS" pod data-pod '{.status.phase} {.spec.nodeName}'
  ck_eq "/mnt/data/hello.txt на $W содержит cka-lab" cka-lab onw "cat /mnt/data/hello.txt"
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Документация: kubernetes.io → Tasks → Configure Pods and Containers →
Configure a Pod to Use a PersistentVolume for Storage.
---
Привязка PV к ноде: spec.nodeAffinity.required.nodeSelectorTerms[].matchExpressions[]
(key kubernetes.io/hostname, operator In, values: [$W]).
PVC привяжется только к PV с тем же storageClassName и подходящими размером и accessMode.
---
PV:
  spec:
    capacity: {storage: 1Gi}
    accessModes: [ReadWriteOnce]
    storageClassName: manual
    persistentVolumeReclaimPolicy: Retain
    hostPath: {path: /mnt/data, type: DirectoryOrCreate}
    nodeAffinity:
      required:
        nodeSelectorTerms:
        - matchExpressions:
          - {key: kubernetes.io/hostname, operator: In, values: [$W]}
В поде: volumes → persistentVolumeClaim.claimName: data-pvc, volumeMounts → /data.
EOF
}

solution() { cat <<EOF
cat <<'YAML' | kubectl apply -f -
apiVersion: v1
kind: PersistentVolume
metadata:
  name: data-pv
spec:
  capacity:
    storage: 1Gi
  accessModes: [ReadWriteOnce]
  storageClassName: manual
  persistentVolumeReclaimPolicy: Retain
  hostPath:
    path: /mnt/data
    type: DirectoryOrCreate
  nodeAffinity:
    required:
      nodeSelectorTerms:
      - matchExpressions:
        - key: kubernetes.io/hostname
          operator: In
          values: [$W]
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: data-pvc
  namespace: $NS
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: manual
  resources:
    requests:
      storage: 500Mi
---
apiVersion: v1
kind: Pod
metadata:
  name: data-pod
  namespace: $NS
spec:
  containers:
  - name: app
    image: $IMG_BUSYBOX
    command: [sh, -c, 'echo cka-lab > /data/hello.txt && sleep 1d']
    volumeMounts:
    - name: data
      mountPath: /data
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: data-pvc
YAML
kubectl -n $NS get pv,pvc,pod -o wide
ssh node01   →   cat /mnt/data/hello.txt
EOF
}

solve() {
  k apply -f - <<EOF
apiVersion: v1
kind: PersistentVolume
metadata: {name: data-pv}
spec:
  capacity: {storage: 1Gi}
  accessModes: [ReadWriteOnce]
  storageClassName: manual
  persistentVolumeReclaimPolicy: Retain
  hostPath: {path: /mnt/data, type: DirectoryOrCreate}
  nodeAffinity:
    required:
      nodeSelectorTerms:
      - matchExpressions: [{key: kubernetes.io/hostname, operator: In, values: [$W]}]
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: data-pvc, namespace: $NS}
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: manual
  resources: {requests: {storage: 500Mi}}
---
apiVersion: v1
kind: Pod
metadata: {name: data-pod, namespace: $NS}
spec:
  containers:
  - name: app
    image: $IMG_BUSYBOX
    command: [sh, -c, 'echo cka-lab > /data/hello.txt && sleep 1d']
    volumeMounts: [{name: data, mountPath: /data}]
  volumes: [{name: data, persistentVolumeClaim: {claimName: data-pvc}}]
EOF
  k -n "$NS" wait pod data-pod --for=condition=Ready --timeout=120s
}

cleanup() {
  k delete ns "$NS" --ignore-not-found --wait=true --timeout=120s
  k delete pv data-pv --ignore-not-found
  onw "rm -rf /mnt/data"
}
