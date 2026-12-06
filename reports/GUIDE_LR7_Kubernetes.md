# ЛР7 — гайд по развёртыванию в Kubernetes (k3d)

Полная методичка: все команды, которые реально использовались при развёртывании
микросервисного приложения Restaurant Booking в кластере k3d/K3s, и разбор ошибок,
которые встретились по пути.

> Все команды выполняются **на сервере** `allah@82.179.250.71`, если не сказано иное.
> Рабочий каталог проекта: `/opt/myproject/project`.

---

## 0. Что получится в итоге

| Что | Где |
|---|---|
| Кластер Kubernetes | k3d, 1 server + 1 agent |
| Namespace | `restaurant` |
| Приложение | gateway (8010) → 4 сервиса (8001–8004) |
| БД | 4 × PostgreSQL на PVC |
| Очередь | RabbitMQ |
| Мониторинг | Prometheus, Loki, Promtail, node-exporter, blackbox, Grafana 10.4 |
| Автоскейлинг | HPA 1→3 по CPU 70% |
| Бэкап | CronJob `pg_dump` раз в сутки |

---

## 1. Подготовка окружения

### 1.1 PATH для k3d

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
hash -r
k3d version
```

### 1.2 Освободить ресурсы (важно на слабом сервере)

У сервера 8 ГБ RAM и HDD. Если параллельно работают Compose-стек и старый кластер —
тормозит всё.

```bash
# посмотреть, что жрёт память и CPU
free -h
ps -eo pid,ppid,cmd,%mem,%cpu --sort=-%cpu | head -n 11

# остановить Compose-стек (данные в томах сохраняются)
cd /opt/myproject/project
docker compose stop

# удалить ненужные старые кластеры
k3d cluster list
k3d cluster delete rental
```

---

## 2. Создание кластера

```bash
k3d cluster create restaurant-booking \
  --api-port 6445 \
  -p "127.0.0.1:8010:8000@loadbalancer" \
  --agents 1 \
  --k3s-arg "--disable=traefik@server:0"

kubectl get nodes
```

Что означают флаги:

| Флаг | Зачем |
|---|---|
| `--api-port 6445` | порт Kubernetes API на хосте |
| `-p "127.0.0.1:8010:8000@loadbalancer"` | внешний 8010 → 8000 пода через loadbalancer |
| `--agents 1` | один worker-узел |
| `--disable=traefik@server:0` | отключаем встроенный Ingress, у нас свой gateway |

Ожидаемый вывод:

```
NAME                              STATUS   ROLES           VERSION
k3d-restaurant-booking-agent-0    Ready    <none>          v1.35.5+k3s1
k3d-restaurant-booking-server-0   Ready    control-plane   v1.35.5+k3s1
```

> Если при создании `Bind for 127.0.0.1:8010 failed: port is already allocated` —
> порт занят. Проверь: `sudo ss -tlnp | grep ':8010 '`. Освободи или возьми другой порт.

---

## 3. Сборка и импорт образов

```bash
cd /opt/myproject/project
git pull
docker compose build
```

```bash
k3d image import \
  restaurant-booking-gateway:latest \
  restaurant-booking-auth-user-service:latest \
  restaurant-booking-restaurant-service:latest \
  restaurant-booking-reservation-service:latest \
  restaurant-booking-review-service:latest \
  -c restaurant-booking
```

Образы мониторинга тоже нужны (если их нет в кластере):

```bash
k3d image import \
  prom/prometheus:latest prom/blackbox-exporter:latest prom/node-exporter:latest \
  grafana/loki:latest grafana/promtail:latest \
  -c restaurant-booking
```

### Если `k3d image import` падает с `content digest ... not found`

Это баг k3d на multi-arch образах. Обход — через tar + `ctr`:

```bash
docker save grafana/grafana:10.4.19 -o /tmp/grafana.tar

docker cp /tmp/grafana.tar k3d-restaurant-booking-server-0:/tmp/grafana.tar
docker cp /tmp/grafana.tar k3d-restaurant-booking-agent-0:/tmp/grafana.tar

docker exec k3d-restaurant-booking-server-0 ctr -n k8s.io images import /tmp/grafana.tar
docker exec k3d-restaurant-booking-agent-0  ctr -n k8s.io images import /tmp/grafana.tar

docker exec k3d-restaurant-booking-server-0 ctr -n k8s.io images ls | grep grafana
```

### Если `container is marked for removal and cannot be started`

Завис служебный контейнер k3d:

```bash
docker rm -f k3d-restaurant-booking-tools
```

---

## 4. Namespace и секреты

```bash
kubectl create namespace restaurant

kubectl -n restaurant create secret generic app-secrets \
  --from-env-file=.env \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl -n restaurant get secret app-secrets
```

> Секреты **не хранятся в репозитории**. Secret создаётся один раз из `.env`.
> Если менял `.env` — повтори команду, `kubectl apply` обновит существующий Secret.

---

## 5. Применение манифестов

Порядок важен:

```bash
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/02-databases.yaml     # 4 БД + RabbitMQ + PVC
kubectl apply -f k8s/03-services.yaml      # 4 микросервиса
kubectl apply -f k8s/04-gateway.yaml       # gateway + LoadBalancer
kubectl apply -f k8s/07-backup.yaml        # CronJob бэкапа
```

Наблюдение за подъёмом:

```bash
kubectl -n restaurant get pods -w
```

Ожидаемо через 2–3 минуты:

```
auth-db-*               1/1   Running
auth-user-service-*     1/1   Running
gateway-*               1/1   Running
rabbitmq-*              1/1   Running
reservation-db-*        1/1   Running
reservation-service-*   1/1   Running
restaurant-db-*         1/1   Running
restaurant-service-*    1/1   Running
review-db-*             1/1   Running
review-service-*        1/1   Running
```

---

## 6. Проверка приложения

```bash
# снаружи через k3d loadbalancer
curl -i http://127.0.0.1:8010/health
```

```
HTTP/1.1 200 OK
Content-Type: application/json; charset=utf-8

{"status":"ok","service":"gateway","timestamp":"2026-12-05T17:44:34.136Z"}
```

```bash
# внутри кластера
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://auth-user-service:8001/health
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://restaurant-service:8002/health
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://reservation-service:8003/health
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://review-service:8004/health
```

### Доступ с ПК

```powershell
ssh -L 8010:127.0.0.1:8010 allah@82.179.250.71
```
Затем в браузере: `http://localhost:8010/health`.

---

## 7. Мониторинг (ЛР6 в Kubernetes)

```bash
kubectl apply -f k8s/05-monitoring.yaml

kubectl -n restaurant get pods -l 'app in (prometheus,grafana,loki,promtail,node-exporter,blackbox-exporter)'
```

Ожидаемо: `prometheus`, `grafana`, `loki`, `blackbox-exporter` по 1 поду,
`promtail` и `node-exporter` — DaemonSet (по поду на узел).

### Grafana

```bash
kubectl -n restaurant port-forward svc/grafana 3000:3000
```

С ПК:

```powershell
ssh -N -L 3000:127.0.0.1:3000 allah@82.179.250.71
```

Браузер: `http://localhost:3000`
Логин: `admin`, пароль: `GRAFANA_PASSWORD` из `.env` (у нас `bigniggapass`).

> **Обязательно два окна**: port-forward на сервере + ssh-туннель на ПК.
> Если port-forward не запущен — SSH пишет `channel 2: open failed: connect failed: Connection refused`.

### Prometheus

```bash
kubectl -n restaurant port-forward svc/prometheus 9090:9090
```

Проверка таргетов:

```bash
kubectl -n restaurant exec deploy/prometheus -- \
  wget -qO- 'http://localhost:9090/api/v1/targets'
```

Проверка, что метрики есть:

```bash
kubectl -n restaurant exec deploy/prometheus -- \
  wget -qO- 'http://localhost:9090/api/v1/query?query=up'
```

### Метрики контейнеров

В k8s cAdvisor не нужен — в K3s встроен metrics-server:

```bash
kubectl top nodes
kubectl top pods -n restaurant
```

### Дашборд

Готовый JSON: `project/Dashboard LR6.json` (классический формат для Grafana 10.4).

Импорт вручную: Grafana → **Dashboards → New → Import → Upload JSON**.

---

## 8. Автоскейлинг (HPA)

```bash
kubectl apply -f k8s/06-hpa.yaml
kubectl -n restaurant get hpa
```

```
NAME                  REFERENCE                        TARGETS       MINPODS  MAXPODS  REPLICAS
auth-user-service     Deployment/auth-user-service     cpu: 1%/70%   1        3        1
gateway               Deployment/gateway               cpu: 1%/70%   1        3        1
reservation-service   Deployment/reservation-service   cpu: 1%/70%   1        3        1
restaurant-service    Deployment/restaurant-service    cpu: 1%/70%   1        3        1
review-service        Deployment/review-service        cpu: 1%/70%   1        3        1
```

> Первые 1–2 минуты `TARGETS` может показывать `cpu: <unknown>` — metrics-server
> ещё не собрал данные. Подожди и обнови.

Проверить, что metrics-server работает:

```bash
kubectl top pods -n restaurant
```

Если `Metrics API not available`:

```bash
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl -n kube-system patch deploy metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
```

---

## 9. Резервное копирование

```bash
kubectl apply -f k8s/07-backup.yaml
kubectl -n restaurant get cronjob postgres-backup
```

Ручной запуск (для проверки):

```bash
kubectl -n restaurant create job --from=cronjob/postgres-backup backup-manual
kubectl -n restaurant logs -f job/backup-manual
```

Ожидаемый вывод:

```
Backup started at 20261206_202256
  -> auth_user_db (auth-db)
  -> restaurant_db (restaurant-db)
  -> reservation_db (reservation-db)
  -> review_db (review-db)
Backup finished:
-rw-r--r-- auth_user_db_20261206_202256.sql.gz       856
-rw-r--r-- reservation_db_20261206_202256.sql.gz    910
-rw-r--r-- restaurant_db_20261206_202256.sql.gz     1.6K
-rw-r--r-- review_db_20261206_202256.sql.gz         847
```

Посмотреть содержимое PVC с дампами (в поде бэкапа каталог `/backup` есть,
в подах БД — **нет**, это нормально):

```bash
kubectl -n restaurant run backup-viewer --rm -it --image=postgres:16-alpine \
  --overrides='{"spec":{"volumes":[{"name":"b","persistentVolumeClaim":{"claimName":"backup-data"}}],"containers":[{"name":"v","image":"postgres:16-alpine","stdin":true,"tty":true,"command":["sh"],"volumeMounts":[{"name":"b","mountPath":"/backup"}]}]}}' \
  -- sh -c 'ls -lh /backup'
```

Восстановление:

```bash
kubectl -n restaurant run restore --rm -it --image=postgres:16-alpine \
  --overrides='{"spec":{"volumes":[{"name":"b","persistentVolumeClaim":{"claimName":"backup-data"}}],"containers":[{"name":"r","image":"postgres:16-alpine","stdin":true,"tty":true,"command":["sh"],"volumeMounts":[{"name":"b","mountPath":"/backup"}]}]}}' \
  -- sh
# внутри:
# zcat /backup/auth_user_db_YYYYMMDD_HHMMSS.sql.gz | \
#   PGPASSWORD=<пароль> psql -h auth-db -U auth_user -d auth_user_db
```

---

## 10. Диагностика (шпаргалка)

```bash
# состояние
kubectl -n restaurant get pods
kubectl -n restaurant get pods -w
kubectl -n restaurant get all
kubectl -n restaurant get svc
kubectl -n restaurant get pvc
kubectl -n restaurant get hpa
kubectl -n restaurant get events --sort-by=.lastTimestamp | tail -20

# логи конкретного пода
kubectl -n restaurant logs <pod> --tail=50
kubectl -n restaurant logs -l app=restaurant-service --tail=50
kubectl -n restaurant logs deploy/restaurant-service --tail=50

# внутрь пода
kubectl -n restaurant exec -it <pod> -- sh

# подробности
kubectl -n restaurant describe pod <pod>
kubectl -n restaurant describe deploy <name>

# перезапуск
kubectl -n restaurant rollout restart deploy <name>
kubectl -n restaurant rollout status deploy <name>

# чистка завершённых подов
kubectl -n restaurant delete pod --field-selector=status.phase=Succeeded
kubectl -n restaurant delete pod --field-selector=status.phase=Failed
```

---

## 11. Ошибки, которые встретились, и их решения

### 11.1 `ImagePullBackOff`

```
Failed to pull image "postgres:16-alpine": ...
```

Образ не импортирован в кластер. Решение:

```bash
k3d image import postgres:16-alpine rabbitmq:3-management-alpine -c restaurant-booking
```

Для образов приложения в манифестах стоит `imagePullPolicy: Never` — они не
тянутся из registry вообще.

### 11.2 `no pg_hba.conf entry for host "10.42.x.x"`

```
FATAL: no pg_hba.conf entry for host "10.42.0.7", user "auth_user", database "auth_user_db"
```

Официальный образ Postgres по умолчанию пускает только с localhost.
В `02-databases.yaml` нужна переменная:

```yaml
- name: POSTGRES_HOST_AUTH_METHOD
  value: md5
```

**Важно:** она работает только при инициализации пустого PVC. Если БД уже создана —
надо удалить PVC и PV (см. 11.3).

### 11.3 `database "auth_user_db" does not exist`

PVC подхватил данные прошлого запуска (например, когда БД создавалась с другим
именем). Полный сброс:

```bash
kubectl -n restaurant delete deploy auth-db restaurant-db reservation-db review-db
kubectl -n restaurant delete pvc --all
kubectl get pv | grep restaurant | awk '{print $1}' | xargs -r kubectl delete pv
kubectl apply -f k8s/02-databases.yaml
```

> **Почему вместе с PV:** `local-path` при удалении PVC переводит PV в `Released`,
> но данные не удаляет. Новый PVC может подхватить старый PV.

### 11.4 `user '$(RABBITMQ_USER)' - invalid credentials`

Kubernetes подставляет `$(VAR)` только из переменных, объявленных **выше** в том же
списке `env`. В `03-services.yaml` порядок должен быть:

```yaml
env:
  - name: RABBITMQ_USER      # сначала
    valueFrom: ...
  - name: RABBITMQ_PASS
    valueFrom: ...
  - name: RABBITMQ_URL       # потом
    value: "amqp://$(RABBITMQ_USER):$(RABBITMQ_PASS)@rabbitmq:5672"
```

### 11.5 RabbitMQ в цикле рестартов

```
Readiness probe failed: command timed out: "rabbitmq-diagnostics -q ping" timed out after 1s
```

На HDD `rabbitmq-diagnostics ping` не укладывается в дефолтную секунду. В
`02-databases.yaml`:

```yaml
readinessProbe:
  exec:
    command: ["rabbitmq-diagnostics", "-q", "ping"]
  initialDelaySeconds: 20
  periodSeconds: 10
  timeoutSeconds: 10
  failureThreshold: 6
livenessProbe:
  exec:
    command: ["rabbitmq-diagnostics", "-q", "ping"]
  initialDelaySeconds: 90
  periodSeconds: 30
  timeoutSeconds: 10
  failureThreshold: 6
```

### 11.6 `ConfigMap "grafana-provisioning" is invalid`

```
a valid config key must consist of alphanumeric characters, '-', '_' or '.'
```

Ключ ConfigMap не может содержать `/`. Было `datasources/datasources.yml`, стало:

```yaml
data:
  datasources.yml: |
    ...
```

и монтирование в подкаталог:

```yaml
volumeMounts:
  - name: provisioning
    mountPath: /etc/grafana/provisioning/datasources
```

### 11.7 blackbox: `no such file config.yml`

```
Error loading config: open /etc/blackbox_exporter/config.yml: no such file or directory
```

ConfigMap отдаёт ключ `blackbox.yml`, а exporter ищет `config.yml`. Решение —
переименовать при монтировании:

```yaml
volumes:
  - name: config
    configMap:
      name: blackbox-config
      items:
        - key: blackbox.yml
          path: config.yml
```

### 11.8 cAdvisor: `RunContainerError`

k3d не разрешает `privileged: true` по умолчанию. cAdvisor из манифеста **удалён**;
метрики контейнеров даёт `metrics-server`, встроенный в K3s:

```bash
kubectl top pods -n restaurant
```

### 11.9 Grafana отвечает по 2 минуты

```
time_ms=120207 ... path=/dashboards status=500
grafana-apiserver ... "http: Handler timeout"
```

В Grafana 12 (`latest`) включён `grafana-apiserver`, который на HDD не тянет.
Зафиксирована версия **10.4.19**:

```yaml
image: grafana/grafana:10.4.19
```

```bash
docker pull grafana/grafana:10.4.19
docker save grafana/grafana:10.4.19 -o /tmp/grafana.tar
docker cp /tmp/grafana.tar k3d-restaurant-booking-server-0:/tmp/grafana.tar
docker exec k3d-restaurant-booking-server-0 ctr -n k8s.io images import /tmp/grafana.tar
kubectl apply -f k8s/05-monitoring.yaml
kubectl -n restaurant exec deploy/grafana -- grafana-server -v   # Version 10.4.19
```

### 11.10 Дашборд пустой после импорта

Экспорт из Grafana 13 — формат `dashboard.grafana.app/v2` (панели в
`spec.elements`). Grafana 10.4 ожидает `panels`. Используй готовый
`project/Dashboard LR6.json` (классический формат, `schemaVersion: 39`).

### 11.11 «No data» в панелях

Панели ссылаются на datasource по `uid`. В provisioning должно быть:

```yaml
datasources:
  - name: Prometheus
    uid: prometheus
    ...
  - name: Loki
    uid: loki
```

### 11.12 `channel 2: open failed: connect failed: Connection refused`

SSH-туннель работает, но на сервере не запущен `port-forward`:

```bash
# на сервере (окно 1)
kubectl -n restaurant port-forward svc/grafana 3000:3000
# на ПК (окно 2)
ssh -N -L 3000:127.0.0.1:3000 allah@82.179.250.71
```

### 11.13 Сервер тормозит / всё в swap

```bash
free -h
kubectl top pods -n restaurant
kubectl top nodes
```

Что помогает:

```bash
k3d cluster delete rental        # старые кластеры
docker compose stop              # если Compose не нужен
docker system prune -f
```

---

## 12. Полный сброс и повторное развёртывание

```bash
# удалить всё приложение
kubectl delete namespace restaurant

# удалить кластер целиком
k3d cluster delete restaurant-booking

# начать заново
k3d cluster create restaurant-booking \
  --api-port 6445 \
  -p "127.0.0.1:8010:8000@loadbalancer" \
  --agents 1 \
  --k3s-arg "--disable=traefik@server:0"

k3d image import \
  restaurant-booking-gateway:latest \
  restaurant-booking-auth-user-service:latest \
  restaurant-booking-restaurant-service:latest \
  restaurant-booking-reservation-service:latest \
  restaurant-booking-review-service:latest \
  prom/prometheus:latest prom/blackbox-exporter:latest prom/node-exporter:latest \
  grafana/grafana:10.4.19 grafana/loki:latest grafana/promtail:latest \
  postgres:16-alpine rabbitmq:3-management-alpine \
  -c restaurant-booking

cd /opt/myproject/project
kubectl create namespace restaurant
kubectl -n restaurant create secret generic app-secrets \
  --from-env-file=.env --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/02-databases.yaml
kubectl apply -f k8s/03-services.yaml
kubectl apply -f k8s/04-gateway.yaml
kubectl apply -f k8s/05-monitoring.yaml
kubectl apply -f k8s/06-hpa.yaml
kubectl apply -f k8s/07-backup.yaml
```

> После `k3d cluster delete` **данные PVC теряются** — они лежат в узлах кластера.

---

## 13. Соответствие файлов

| Файл | Что внутри |
|---|---|
| `k8s/00-namespace.yaml` | Namespace `restaurant` |
| `k8s/02-databases.yaml` | 4 × PVC + PostgreSQL, RabbitMQ |
| `k8s/03-services.yaml` | 4 микросервиса + Services |
| `k8s/04-gateway.yaml` | gateway + LoadBalancer |
| `k8s/05-monitoring.yaml` | Prometheus, Loki, Promtail, node-exporter, blackbox, Grafana + ConfigMap |
| `k8s/06-hpa.yaml` | 5 × HPA |
| `k8s/07-backup.yaml` | PVC + CronJob pg_dump |
| `k8s/README_DEPLOY.md` | краткая инструкция |
| `Dashboard LR6.json` | дашборд Grafana (классический формат) |
