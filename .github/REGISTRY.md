# Реестр образов (ДЗ8). CI пушит сюда тег sha-<commit>, кластер тянет их
# через imagePullSecret ghcr-pull. Ниже — план действий для владельца
# репозитория. Значений секретов здесь нет и быть не должно.

## Что настроить в GitHub (один раз)

### 1. Права workflow на запись пакетов

Settings → Actions → General → Workflow permissions:

- выбрать **Read and write permissions**;
- сохранить.

Иначе `GITHUB_TOKEN` не сможет пушить в GHCR и джоба `release` упадёт
с `denied: installation not allowed to Create organization package` или
`permission_denied`.

### 2. Доступ кластера к GHCR

Сервер ходит в GHCR как обычный пользователь. Нужен PAT (classic) с
единственным scope `read:packages`:

```
https://github.com/settings/tokens
→ Generate new token (classic)
→ scope: read:packages
```

Затем на сервере (один раз):

```bash
kubectl -n restaurant create secret docker-registry ghcr-pull \
  --docker-server=ghcr.io \
  --docker-username=<github-логин> \
  --docker-password=<PAT с read:packages>
```

Если secret уже был — заменить:

```bash
kubectl -n restaurant delete secret ghcr-pull
# и повторить create выше
```

Проверить:

```bash
kubectl -n restaurant get secret ghcr-pull -o jsonpath='{.type}'
# kubernetes.io/dockerconfigjson
```

> Для публичного репозитория пакеты GHCR по умолчанию **приватные**.
> Можно вместо PAT сделать пакеты публичными:
> GitHub → Packages → каждый пакет → Package settings → Change visibility.
> Но тогда `imagePullSecret` не нужен — он просто будет игнорироваться.

## Какие образы публикуются

| Сервис | Образ | Dockerfile |
|---|---|---|
| gateway | `ghcr.io/nillkiga/restaurant-booking/gateway` | `project/gateway/Dockerfile` |
| auth-user-service | `ghcr.io/nillkiga/restaurant-booking/auth-user-service` | `project/services/auth-user-service/Dockerfile` |
| restaurant-service | `ghcr.io/nillkiga/restaurant-booking/restaurant-service` | `project/services/restaurant-service/Dockerfile` |
| reservation-service | `ghcr.io/nillkiga/restaurant-booking/reservation-service` | `project/services/reservation-service/Dockerfile` |
| review-service | `ghcr.io/nillkiga/restaurant-booking/review-service` | `project/services/review-service/Dockerfile` |

Теги: `sha-<первые 12 символов коммита>` (immutable, используется деплоем)
и `latest` (удобно для ручного `docker pull`).

## Проверка вручную

После первого зелёного прогона:

```bash
docker pull ghcr.io/nillkiga/restaurant-booking/gateway:sha-<commit>
```

или в UI: https://github.com/Nillkiga?tab=packages
