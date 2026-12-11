#!/usr/bin/env bash
# ----------------------------------------------------------------------------
# ДЗ8: деплой приложения в k3d через kustomize.
#
# Что делает:
#   1. kustomize edit set image — подставляет тег sha-<commit> (или заданный)
#      во все 5 образов prod-overlay;
#   2. docker pull — если образа нет локально;
#   3. k3d image import — заливает образы в узлы кластера;
#   4. kubectl apply -k — применяет манифесты;
#   5. rollout status — ждёт готовности;
#   6. при провале — откат уже обновлённых Deployment'ов.
#
# Запуск (на сервере, из каталога project/):
#   ./scripts/k8s-deploy.sh                      # тег = sha-<git rev-parse --short=12>
#   ./scripts/k8s-deploy.sh sha-abc123def456     # конкретный тег
#   TAG=latest ./scripts/k8s-deploy.sh           # через переменную
#
# CI (.github/workflows/deploy.yml) содержит ту же логику inline — файл нужен
# для ручного повторения и для отчёта.
# ----------------------------------------------------------------------------
set -euo pipefail

IMAGE_PREFIX="${IMAGE_PREFIX:-ghcr.io/nillkiga/restaurant-booking}"
NAMESPACE="${NAMESPACE:-restaurant}"
CLUSTER="${K3D_CLUSTER:-restaurant-booking}"
OVERLAY="k8s/overlays/prod"
SERVICES="gateway auth-user-service restaurant-service reservation-service review-service"

TAG="${1:-${TAG:-}}"
if [ -z "$TAG" ]; then
    TAG="sha-$(git rev-parse --short=12 HEAD)"
fi

echo "== image prefix: $IMAGE_PREFIX"
echo "== tag:          $TAG"

# SSH-сессии и CI не читают ~/.bashrc: ~/.local/bin (куда ставится k3d)
# может отсутствовать в PATH.
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"

for bin in kubectl kustomize k3d docker; do
    command -v "$bin" >/dev/null 2>&1 || { echo "$bin не найден в PATH ($PATH)" >&2; exit 1; }
done

# --- предварительные проверки: без них rollout будет ждать вечно -------------

if ! kubectl -n "$NAMESPACE" get secret ghcr-pull >/dev/null 2>&1; then
    echo "В namespace $NAMESPACE нет Secret ghcr-pull." >&2
    echo "Создать:" >&2
    echo "  kubectl -n $NAMESPACE create secret docker-registry ghcr-pull \\" >&2
    echo "    --docker-server=ghcr.io --docker-username=<логин> --docker-password=<PAT read:packages>" >&2
    exit 1
fi

echo "== 1. set image"
(cd "$OVERLAY" && for svc in $SERVICES; do
    kustomize edit set image "$IMAGE_PREFIX/$svc=$IMAGE_PREFIX/$svc:$TAG"
done)

echo "== 2. docker pull (только недостающие)"
for svc in $SERVICES; do
    if docker image inspect "$IMAGE_PREFIX/$svc:$TAG" >/dev/null 2>&1; then
        echo "   $svc — уже есть"
    else
        docker pull "$IMAGE_PREFIX/$svc:$TAG"
    fi
done

# k3d не видит образы docker-демона хоста: их нужно импортировать в узлы
# кластера, иначе поды уходят в ImagePullBackOff (kubelet внутри k3d-узла
# не читает imagePullSecret хоста).
echo "== 3. k3d image import"
images=""
for svc in $SERVICES; do
    images="$images $IMAGE_PREFIX/$svc:$TAG"
done
# shellcheck disable=SC2086
k3d image import $images -c "$CLUSTER"

echo "== 4. apply"
kubectl apply -k "$OVERLAY"

echo "== 5. rollout"
ROLLED=""
ROLLOUT_OK=1
for svc in $SERVICES; do
    if kubectl -n "$NAMESPACE" rollout status "deploy/$svc" --timeout=180s; then
        ROLLED="$ROLLED $svc"
    else
        ROLLOUT_OK=0
        break
    fi
done

if [ "$ROLLOUT_OK" -ne 1 ]; then
    echo "rollout failed, откатываем:$ROLLED" >&2
    for svc in $ROLLED; do
        kubectl -n "$NAMESPACE" rollout undo "deploy/$svc" || true
    done
    kubectl -n "$NAMESPACE" get pods -o wide
    exit 1
fi

echo "== 6. итог"
kubectl -n "$NAMESPACE" get deploy -o wide
kubectl -n "$NAMESPACE" get pods
