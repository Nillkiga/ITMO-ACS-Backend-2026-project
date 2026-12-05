# ЛР7 — развёртывание в k3d (Kubernetes)

Кластер уже создан с пробросом **8010 → 8000** на loadbalancer:

```bash
k3d cluster create restaurant-booking \
  --api-port 6445 \
  -p "127.0.0.1:8010:8000@loadbalancer" \
  --agents 1 \
  --k3s-arg "--disable=traefik@server:0"
```

## 1. Собрать и импортировать образы

```bash
cd /opt/myproject/project
docker compose build            # или docker compose --env-file .env.ci build
k3d image import \
  restaurant-booking-gateway:latest \
  restaurant-booking-auth-user-service:latest \
  restaurant-booking-restaurant-service:latest \
  restaurant-booking-reservation-service:latest \
  restaurant-booking-review-service:latest \
  -c restaurant-booking
```

## 2. Вставить настоящие секреты

Открой `k8s/01-secrets.yaml` и замени все `CHANGE_ME_*` значениями из `project/.env`.

Быстрый способ — сгенерировать Secret прямо из `.env`, не редактируя файл:

```bash
cd /opt/myproject/project
kubectl create namespace restaurant --dry-run=client -o yaml | kubectl apply -f -

kubectl -n restaurant create secret generic app-secrets \
  --from-env-file=.env \
  --dry-run=client -o yaml | kubectl apply -f -
```

> После этого `k8s/01-secrets.yaml` применять **не нужно** — Secret уже создан.
> Если применяешь файл, сначала замени значения, иначе сервисы не стартуют.

## 3. Применить манифесты по порядку

```bash
cd /opt/myproject/project
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/02-databases.yaml
kubectl apply -f k8s/03-services.yaml
kubectl apply -f k8s/04-gateway.yaml
kubectl apply -f k8s/06-hpa.yaml
```

Или всё сразу (порядок задан номерами файлов):

```bash
kubectl apply -f k8s/
```

## 4. Проверить

```bash
kubectl -n restaurant get pods -w
kubectl -n restaurant get svc
kubectl -n restaurant get pvc
kubectl -n restaurant get hpa
```

Все поды должны быть `Running`, а `READY` — `1/1`.

## 5. Открыть приложение

```bash
curl -i http://127.0.0.1:8010/health
```

В браузере: `http://82.179.250.71:8010/health` (если UFW/провайдер разрешают).
Либо через SSH-туннель с ПК:

```powershell
ssh -L 8010:127.0.0.1:8010 allah@82.179.250.71
```

## 6. Мониторинг (ЛР6 в кластере)

```bash
kubectl apply -f k8s/05-monitoring.yaml
kubectl -n restaurant get pods -l app=grafana
```

Grafana доступна через port-forward:

```bash
kubectl -n restaurant port-forward svc/grafana 3000:3000
```

С ПК — через двойной туннель:

```powershell
ssh -L 3000:127.0.0.1:3000 allah@82.179.250.71
# затем на сервере: kubectl -n restaurant port-forward svc/grafana 3000:3000
```

Логин `admin`, пароль — `GRAFANA_PASSWORD` из `.env`.

## 7. Удаление

```bash
kubectl delete namespace restaurant
# или
k3d cluster delete restaurant-booking
```

## Что где

| Файл | Содержимое |
|---|---|
| `00-namespace.yaml` | namespace `restaurant` |
| `01-secrets.yaml` | Secret с паролями (шаблон) |
| `02-databases.yaml` | 4 PostgreSQL + RabbitMQ + PVC |
| `03-services.yaml` | 4 микросервиса + Services |
| `04-gateway.yaml` | gateway (LoadBalancer) |
| `05-monitoring.yaml` | Prometheus, Loki, Promtail, Grafana, exporters |
| `06-hpa.yaml` | автоскейлинг по CPU |

## Ограничения (для отчёта)

- Один узел k3d → **SPOF**, как и в ДЗ7.
- `local-path` PVC привязаны к узлу; при удалении кластера данные теряются.
- Логи Loki — в `emptyDir`, после рестарта пода пропадают.
- Sentry и алерты не настроены.
- HPA работает только при наличии metrics-server (в k3s он есть).
