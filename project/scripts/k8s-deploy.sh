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

if ! command -v kustomize >/dev/null 2>&1; then
    echo "kustomize не найден. Поставь: https://kubectl.docs.kubernetes.io/installation/kustomize/" >&2
    exit 1
fi

echo "== 1. set image"
cd "$OVERLAY"
for svc in $SERVICES; do
    kustomize edit set image "$IMAGE_PREFIX/$svc=$IMAGE_PREFIX/$svc:$TAG"
done
cd - >/dev/null

echo "== 2. apply"
kubectl apply -k "$OVERLAY"

echo "== 3. rollout"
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

echo "== 4. итог"
kubectl -n "$NAMESPACE" get deploy -o wide
kubectl -n "$NAMESPACE" get pods
