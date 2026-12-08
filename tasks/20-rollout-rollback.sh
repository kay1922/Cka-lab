# shellcheck shell=bash
TITLE="Rolling update и rollback"
DOMAIN="Workloads & Scheduling"
WEIGHT=5
SUMMARY="Deployment: rollout history/undo, стратегия RollingUpdate, change-cause"

IMG_OLD="nginx:1.26-alpine"
IMG_BAD="nginx:1.26-alpine-hotfix"

task() { cat <<EOF
Терминал: kubectl · Namespace: $NS

Deployment web (4 реплики) работал на образе $IMG_OLD. Вчера выкатили «хотфикс»,
и выкатка застряла: новые поды не стартуют.

Задание:
1) Верни deployment web на предыдущую рабочую ревизию.
2) Настрой стратегию обновления: RollingUpdate с maxSurge 1 и maxUnavailable 0.
3) Обнови deployment web на образ $IMG_NGINX и добавь к deployment аннотацию
   kubernetes.io/change-cause со значением «upgrade to 1.27».

Ограничения:
- deployment web не удалять и не пересоздавать.

Готово, когда: все 4 реплики web Ready на $IMG_NGINX, а в kubectl -n $NS rollout history deploy web
видны откат на рабочую ревизию и обновление «upgrade to 1.27».
EOF
}

setup() {
  ns_fresh "$NS"
  k -n "$NS" create deployment web --image="$IMG_OLD" --replicas=4
  k -n "$NS" rollout status deploy/web --timeout=180s
  k -n "$NS" set image deploy/web "nginx=$IMG_BAD"
  k -n "$NS" annotate deploy/web kubernetes.io/change-cause="hotfix" --overwrite
  wait_for 120 bash -c "kubectl --context $CTX -n $NS get pods | grep -qE 'ErrImagePull|ImagePullBackOff'"
  k -n "$NS" get deploy web -o jsonpath='{.metadata.uid}' >"$STATE/t20-uid"
}

# revision of the ReplicaSet running the given image (empty if none)
_rs_rev() {
  k -n "$NS" get rs -o json | python3 -c '
import json,sys; img=sys.argv[1]
for r in json.load(sys.stdin)["items"]:
    if r["spec"]["template"]["spec"]["containers"][0]["image"]==img:
        print(r["metadata"]["annotations"].get("deployment.kubernetes.io/revision","")); break' "$1"
}
# the working image was restored after the bad rollout: its RS revision is newer than the bad one
_rolled_back() { local o b; o="$(_rs_rev "$IMG_OLD")"; b="$(_rs_rev "$IMG_BAD")"; [[ -n "$o" && -n "$b" ]] && (( o > b )); }
_same_uid() { [[ "$(jp -n "$NS" deploy web '{.metadata.uid}')" == "$(cat "$STATE/t20-uid" 2>/dev/null)" ]]; }

check() {
  ck "был откат на рабочую ревизию ($IMG_OLD после хотфикса)" _rolled_back
  ck_eq "стратегия RollingUpdate, maxSurge 1, maxUnavailable 0" "RollingUpdate 1 0" \
    jp -n "$NS" deploy web '{.spec.strategy.type} {.spec.strategy.rollingUpdate.maxSurge} {.spec.strategy.rollingUpdate.maxUnavailable}'
  ck_eq "образ $IMG_NGINX" "$IMG_NGINX" jp -n "$NS" deploy web '{.spec.template.spec.containers[0].image}'
  ck_eq "change-cause «upgrade to 1.27»" "upgrade to 1.27" jp -n "$NS" deploy web '{.metadata.annotations.kubernetes\.io/change-cause}'
  ck "выкатка завершена, 4 реплики Ready" k -n "$NS" rollout status deploy/web --timeout=90s
  ck "deployment не пересоздан" _same_uid
}

# Hint levels are separated by a line '---' (1: where to look, 2: what/mechanism, 3: almost the solution)
hint() { cat <<EOF
Посмотри историю выкаток и текущее состояние:
  kubectl -n $NS rollout history deploy web
  kubectl -n $NS rollout status deploy web
---
Откат делается командой kubectl rollout undo (можно с --to-revision=N).
Параметры стратегии — в spec.strategy.rollingUpdate (kubectl edit или patch).
Аннотацию change-cause ставят командой kubectl annotate.
---
  kubectl -n $NS rollout undo deploy web
  kubectl -n $NS patch deploy web -p '{"spec":{"strategy":{"type":"RollingUpdate","rollingUpdate":{"maxSurge":1,"maxUnavailable":0}}}}'
  kubectl -n $NS set image deploy web nginx=$IMG_NGINX
  kubectl -n $NS annotate deploy web kubernetes.io/change-cause="upgrade to 1.27" --overwrite
EOF
}

solution() { cat <<EOF
kubectl -n $NS rollout history deploy web          # 1 — рабочая, 2 — hotfix
kubectl -n $NS get pods                            # ImagePullBackOff у новых подов
kubectl -n $NS rollout undo deploy web             # (или --to-revision=1)
kubectl -n $NS rollout status deploy web
kubectl -n $NS patch deploy web -p '{"spec":{"strategy":{"type":"RollingUpdate","rollingUpdate":{"maxSurge":1,"maxUnavailable":0}}}}'
kubectl -n $NS set image deploy web nginx=$IMG_NGINX
kubectl -n $NS annotate deploy web kubernetes.io/change-cause="upgrade to 1.27" --overwrite
kubectl -n $NS rollout status deploy web
kubectl -n $NS rollout history deploy web
EOF
}

solve() {
  k -n "$NS" rollout undo deploy/web
  k -n "$NS" rollout status deploy/web --timeout=180s
  k -n "$NS" patch deploy web -p '{"spec":{"strategy":{"type":"RollingUpdate","rollingUpdate":{"maxSurge":1,"maxUnavailable":0}}}}'
  k -n "$NS" set image deploy/web "nginx=$IMG_NGINX"
  k -n "$NS" annotate deploy/web kubernetes.io/change-cause="upgrade to 1.27" --overwrite
  k -n "$NS" rollout status deploy/web --timeout=180s
}

cleanup() { k delete ns "$NS" --ignore-not-found --wait=false; rm -f "$STATE/t20-uid"; }
