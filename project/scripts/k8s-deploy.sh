#!/usr/bin/env bash
# ----------------------------------------------------------------------------
# ДЗ8: деплой приложения в k3d через kustomize.
#
# Что делает:
#   1. kustomize edit set image — подставляет тег sha-<commit> (или заданный)
#      во все 5 образов prod-overlay;
#   2. kubectl apply -k — применяет манифесты;
#   3. rollout status — ждёт готовности;
#   4. при провале — откат уже обновлённых Deployment'ов.
#
# Запуск (на сервере, из каталога project/):
#   ./scripts/k8s-deploy.sh                      # тег = sha-<git rev-parse --short=12>
#   ./scripts/k8s-deploy.sh sha-abc123def456     # конкретный тег
#   TAG=latest ./scripts/k8s-deploy.sh           # через переменную
#
# CI вызывает эту же логику inline внутри .github/workflows/deploy.yml —
# файл нужен для ручного повторения и для отчёта.
# ----------------------------------------------------------------------------
set -euo pipefail

IMAGE_PREFIX="${IMAGE_PREFIX:-ghcr.io/nillkiga/restaurant-booking}"
NAMESPACE="${NAMESPACE:-restaurant}"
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

if ! command -v kustomize >/dev/null 2>&1; then
    echo "kustomize не найден. Поставь: https://kubectl.docs.kubernetes.io/installation/kustomize/" >&2
    exit 1
fi

# --- предварительные проверки: без них rollout будет ждать вечно -------------

if ! kubectl -n "$NAMESPACE" get secret ghcr-pull >/dev/null 2>&1; then
    echo "В namespace $NAMESPACE нет Secret ghcr-pull — кластер не сможет тянуть образы." >&2
    echo "Создать:" >&2
    echo "  kubectl -n $NAMESPACE create secret docker-registry ghcr-pull \\" >&2
    echo "    --docker-server=ghcr.io --docker-username=<логин> --docker-password=<PAT read:packages>" >&2
    exit 1
fi

if ! docker image inspect "$IMAGE_PREFIX/gateway:$TAG" >/dev/null 2>&1; then
    echo "Локально нет образа $IMAGE_PREFIX/gateway:$TAG." >&2
    echo "Скачиваем все 5 образов из registry..." >&2
    for svc in $SERVICES; do
        docker pull "$IMAGE_PREFIX/$svc:$TAG"
    done
fi

echo "== 1. set image"
cd "$OVERLAY"
for svc in $SERVICES; do
    kustomize edit set image "$IMAGE_PREFIX/$svc=$IMAGE_PREFIX/$svc:$TAG"
done
cd - >/dev/null

# k3d не видит образы docker-демона хоста: их нужно импортировать в узлы
# кластера, иначе поды уходят в ImagePullBackOff.
CLUSTER="${K3D_CLUSTER:-restaurant-booking}"
if command -v k3d >/dev/null 2>&1; then
    echo "== 2. import в кластер k3d ($CLUSTER)"
    images=""
    for svc in $SERVICES; do
        images="$images $IMAGE_PREFIX/$svc:$TAG"
    done
    # shellcheck disable=SC2086
    k3d image import $images -c "$CLUSTER"
fi

echo "== 3. apply"
kubectl apply -k "$OVERLAY"

echo "== 4. rollout"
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

echo "== 5. итог"
kubectl -n "$NAMESPACE" get deploy -o wide
kubectl -n "$NAMESPACE" get pods
