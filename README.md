# CKA-лаборатория на kind

Тренажёр для подготовки к CKA прямо на этой VM: кластер kubeadm внутри Docker (kind), 24 задачи по разделам
экзамена с автоматической проверкой, терминал «как на экзамене», пошаговые подсказки и режим экзамена с таймером.

## Что внутри

| Компонент | Версия / детали |
|---|---|
| Кластер `kind-cka` | `cka-control-plane` (controlplane) + `cka-worker` (node01), kubeadm, static pods, kubelet под systemd, crictl |
| Kubernetes | v1.36.4 — на минорную ниже экзаменационной v1.37, чтобы работала задача на апгрейд |
| CNI | Calico v3.33.1 (podSubnet 10.244.0.0/16, NetworkPolicy работают) |
| Аддоны | metrics-server v0.9.1 (`--kubelet-insecure-tls`), CRD Gateway API v1.7.0 (standard), StorageClass `standard` |
| Терминал `cka-jump` | Ubuntu 24.04, пользователь candidate: kubectl v1.36.4 + `k` + completion, helm, jq, yq, tmux, vim, nano |
| На VM (`~/.local/bin`) | kind v0.33.0, kubectl v1.37.3, helm v4.3.3 |

Версии закреплены в `lib/common.sh`. Ноды ограничены по памяти/CPU (`docker update`), порты на хост не пробрасываются —
VM общая, на ней работают другие сервисы.

## Быстрый старт

```bash
./lab up          # поднять кластер, аддоны, терминал и агент (~4 мин)
./lab shell       # войти в терминал как на экзамене
```

В терминале (`./lab shell`):

```bash
lab list                # задачи
lab start 3             # выдать задачу 3 — условие появится сразу
lab random net          # или случайную (ts | arch | net | work | storage)
question                # условие текущей задачи ещё раз
hint                    # подсказка: каждый вызов открывает следующий уровень (их 3)
ssh controlplane        # на ноду, затем sudo -i  (так же: ssh node01)
lab check 3             # проверить: ✔/✘ по каждому пункту и счёт
lab clean 3             # убрать задачу
```

При входе в `./lab shell` сразу печатается условие последней выданной задачи (и список остальных активных).

## Команды `./lab` на VM

| Команда | Что делает |
|---|---|
| `up` / `down` / `reset` | создать / удалить / пересоздать всё (кластер, терминал, агент) |
| `status` | ноды, проблемные поды, активные задачи |
| `list` | задачи: раздел, вес, последний результат, что тренирует |
| `start N` / `random [раздел]` | подготовить задачу и показать условие (вывод подготовки — в `.state/logs/NN.log`) |
| `task N` | условие задачи |
| `check N` | проверка; результат и время пишутся в `.state/results.tsv` |
| `hint N` | следующий уровень подсказки (1 — куда смотреть, 2 — что не так, 3 — почти решение) |
| `solution N` | полное решение |
| `clean N` | убрать следы задачи |
| `exam new [K] [--with-upgrade]` / `exam status` / `exam end` | экзамен из K задач (по умолчанию 10) пропорционально весам разделов, таймер ~7 мин/задачу, итог в % (проходной 66%) |
| `shell` | терминал как на экзамене (jump-хост) |
| `ssh cp` / `ssh w` | служебный вход в ноду сразу под root |
| `agent [stop]` | запустить / остановить агент (нужен для команды `lab` в терминале) |

Из терминала доступны `list, status, start, random, task, check, clean, exam`. `solution`, `reset`, `down` и прочее —
только на VM: у терминала нет доступа к Docker, команды он передаёт агенту (`lib/agent.sh`, systemd user-сервис
`cka-lab-agent`), а тот выполняет только команды из белого списка. Журнал запросов: `.state/logs/agent.log`.

## Задачи

| № | Раздел | Задача |
|---|---|---|
| 01 | Troubleshooting | kube-apiserver не стартует |
| 02 | Troubleshooting | Нода node01 в NotReady |
| 03 | Troubleshooting | Сервис без endpoints |
| 04 | Troubleshooting | Deployment в CreateContainerConfigError |
| 05 | Troubleshooting | Поды не резолвят сервисы по имени |
| 06 | Cluster Architecture | Апгрейд кластера kubeadm 1.36 → 1.37 (**необратимо**, после — `./lab reset`) |
| 07 | Cluster Architecture | Backup и restore etcd |
| 08 | Cluster Architecture | Static pod на воркере |
| 09 | Cluster Architecture | RBAC для ServiceAccount |
| 10 | Cluster Architecture | Helm: install, upgrade, rollback |
| 11 | Cluster Architecture | Kustomize overlay (файлы — `~/work/t11` в терминале, `work/t11` на VM) |
| 12 | Services & Networking | NetworkPolicy (проверяется реальным трафиком) |
| 13 | Services & Networking | Сервис NodePort |
| 14 | Services & Networking | Миграция Ingress → Gateway API |
| 15 | Workloads & Scheduling | Pod в Pending: nodeSelector и taint |
| 16 | Workloads & Scheduling | Native sidecar для логов |
| 17 | Workloads & Scheduling | HPA показывает `<unknown>` |
| 18 | Storage | PV hostPath, PVC и под |
| 19 | Storage | StorageClass fast по умолчанию |
| 20 | Workloads & Scheduling | Rolling update и rollback |
| 21 | Services & Networking | Ingress: маршрутизация по путям |
| 22 | Troubleshooting | node01 потеряла связь с API-сервером |
| 23 | Troubleshooting | Поды не стартуют: ImagePullBackOff |
| 24 | Cluster Architecture | ClusterRole для мониторинга |

У каждой задачи свой namespace `tNN`. Задачи 01, 02, 05, 06, 07, 15, 22 ломают общие компоненты (control plane, DNS,
taint на воркере) — решай их по одной и делай `clean`, прежде чем браться за другую.

Особенности:
- **07** — после переключения etcd компоненты control plane перезапускаются, это занимает 2–4 минуты (при частых
  повторах kubelet увеличивает паузы до 5 минут).
- **06** — в режим экзамена и в `random` по умолчанию не попадает.

Задачи 20–24 — по мотивам прежней версии лаборатории на KVM/libvirt (она сохранена в истории git, тег `kvm-legacy`).

## Результаты

`.state/results.tsv`: дата, задача, раздел, пройдено/всего проверок, время решения (от `start` до `check`),
режим (practice/exam), сколько уровней подсказок было взято.

## Как добавить задачу

Скопируй любой `tasks/NN-slug.sh` под новым номером. Поля: `TITLE`, `DOMAIN` (одно из пяти названий разделов),
`WEIGHT`, `SUMMARY`; функции `task`, `setup`, `check`, `hint` (уровни разделяются строкой `---`), `solution`,
`cleanup`; опционально `solve` (исполняемое решение для самопроверки), `DISRUPTIVE=1`, `BROKEN="причина"`.
kubectl/helm вызывай только через `k`/`hlm` из `lib/common.sh` — они всегда работают с контекстом `kind-cka`.

Самопроверка задачи: `./lab _selftest N` (setup → check должен упасть → solve → check должен пройти → cleanup).

## Структура

```
lab                     CLI
lib/common.sh           версии, обёртки k/hlm/on, фреймворк проверок
lib/agent.sh            агент для команд из терминала
tasks/NN-*.sh           задачи
cluster/kind.yaml       конфигурация kind
cluster/jumphost/       образ терминала; bin/ (question, hint, lab, login.sh) монтируется без пересборки
work/                   рабочие файлы задач (= ~/work в терминале)
.state/                 результаты, логи, активные задачи, условия, подсказки
CLAUDE.md               правила для Claude-экзаменатора (локальный, в git не хранится)
```
