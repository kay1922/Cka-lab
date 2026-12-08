# shellcheck shell=bash
TITLE="Kustomize overlay"
DOMAIN="Cluster Architecture"
WEIGHT=5
SUMMARY="Kustomize: overlay, namespace, namePrefix, replicas, images, labels"

DIR="$WORK/t11"

task() { cat <<EOF
Терминал: kubectl · Каталог: ~/work/t11 (в ./lab shell; на VM — $DIR)

В ~/work/t11/base лежит kustomize-base приложения web:
Deployment web (1 реплика, образ nginx:1.25) и Service web.

Задание:
Создай overlay ~/work/t11/overlays/prod (kustomization.yaml), который использует
этот base и:
  1) разворачивает все ресурсы в namespace $NS;
  2) добавляет к именам всех ресурсов префикс prod-;
  3) задаёт deployment web 3 реплики;
  4) меняет образ nginx на $IMG_NGINX;
  5) добавляет лейбл env=prod ко всем ресурсам и к шаблону подов deployment
     (селекторы менять не нужно).
Затем примени overlay в кластер.

Ограничения:
- файлы в base не изменять.

Готово, когда: в $NS работают deployment prod-web (3 реплики Ready) и service prod-web.
EOF
}

setup() {
  ns_fresh "$NS"
  rm -rf "$DIR"; mkdir -p "$DIR/base"
  cat >"$DIR/base/deployment.yaml" <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
  labels: {app: web}
spec:
  replicas: 1
  selector:
    matchLabels: {app: web}
  template:
    metadata:
      labels: {app: web}
    spec:
      containers:
      - name: nginx
        image: nginx:1.25
        ports:
        - containerPort: 80
EOF
  cat >"$DIR/base/service.yaml" <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: web
  labels: {app: web}
spec:
  selector: {app: web}
  ports:
  - port: 80
    targetPort: 80
EOF
  cat >"$DIR/base/kustomization.yaml" <<'EOF'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
- deployment.yaml
- service.yaml
EOF
  (cd "$DIR/base" && sha256sum ./*.yaml) >"$STATE/t11-base.sha256"
}

check() {
  ck "overlay собирается (kubectl kustomize)" kubectl kustomize "$DIR/overlays/prod"
  ck "base не изменён" bash -c "cd '$DIR/base' && sha256sum -c --quiet '$STATE/t11-base.sha256'"
  ck_eq "deployment prod-web: 3 реплики" 3 jp -n "$NS" deploy prod-web '{.spec.replicas}'
  ck_eq "образ $IMG_NGINX" "$IMG_NGINX" jp -n "$NS" deploy prod-web '{.spec.template.spec.containers[0].image}'
  ck_eq "лейбл env=prod на deployment" prod jp -n "$NS" deploy prod-web '{.metadata.labels.env}'
  ck_eq "лейбл env=prod в шаблоне пода" prod jp -n "$NS" deploy prod-web '{.spec.template.metadata.labels.env}'
  ck_eq "service prod-web с лейблом env=prod" prod jp -n "$NS" svc prod-web '{.metadata.labels.env}'
  ck "3 реплики Ready" k -n "$NS" rollout status deploy/prod-web --timeout=90s
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Документация: kubernetes.io → Tasks → Manage Kubernetes Objects →
Declarative Management of Kubernetes Objects Using Kustomize.
Посмотреть результат без применения: kubectl kustomize <dir>
---
Нужные поля overlays/prod/kustomization.yaml: resources (путь к base: ../../base),
namespace, namePrefix, replicas, images, labels. Применить: kubectl apply -k <dir>
---
replicas:
- name: web
  count: 3
images:
- name: nginx
  newTag: ${IMG_NGINX#nginx:}
labels:
- pairs:
    env: prod
  includeTemplates: true    # лейбл попадёт и в шаблон подов; селекторы не меняются
EOF
}

solution() { cat <<EOF
cd ~/work/t11
mkdir -p overlays/prod
cat > overlays/prod/kustomization.yaml <<'YAML'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
- ../../base
namespace: $NS
namePrefix: prod-
replicas:
- name: web
  count: 3
images:
- name: nginx
  newTag: ${IMG_NGINX#nginx:}
labels:
- pairs:
    env: prod
  includeTemplates: true
YAML
kubectl kustomize overlays/prod
kubectl apply -k overlays/prod
EOF
}

solve() {
  mkdir -p "$DIR/overlays/prod"
  cat >"$DIR/overlays/prod/kustomization.yaml" <<EOF
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
- ../../base
namespace: $NS
namePrefix: prod-
replicas:
- name: web
  count: 3
images:
- name: nginx
  newTag: ${IMG_NGINX#nginx:}
labels:
- pairs:
    env: prod
  includeTemplates: true
EOF
  k apply -k "$DIR/overlays/prod"
}

cleanup() {
  k delete ns "$NS" --ignore-not-found --wait=false
  rm -rf "$DIR" "$STATE/t11-base.sha256"
}
