# Отчёт по лабораторной работе №7

## «Облачное развёртывание веб-приложения»

---

**Дисциплина:** Расширенный курс по бэкенд-разработке в среде Node.JS
**Университет:** ИТМО
**Тема:** Настройка облачного развёртывания и оркестрации микросервисного веб-приложения
**Проект:** Restaurant Booking (приложение для бронирования столиков в ресторанах)

**Выполнил:** [ФИО]
**Группа:** [ГРУППА]
**Проверил:** Добряков Д. И.

Санкт-Петербург, 2026 г.

---

## 1. Задание

> Настроить облачное развёртывание и оркестрацию для своего микросервисного веб-приложения в облачной инфраструктуре (Kubernetes / Managed Cloud Services) согласно техническому дизайну, разработанному в рамках ДЗ7.

**Фактически сделано:** приложение развёрнуто в изолированном кластере **Kubernetes (k3d / K3s)** на сервере, с сохранением всех компонентов архитектуры из ДЗ7: четыре микросервиса, API Gateway, четыре экземпляра PostgreSQL, RabbitMQ, мониторинг и резервное копирование.

---

## 2. Исходные данные

| Параметр | Значение |
|---|---|
| Сервер | `82.179.250.71`, Ubuntu 26.04 LTS |
| CPU / RAM / Диск | Intel Core i7-6700K (4 ядра / 8 потоков) / 8 ГБ DDR4 / 500 ГБ HDD |
| Оркестратор | k3d v5.9.0 (K3s v1.35.5) |
| Количество узлов | 1 server + 1 agent (на одном физическом хосте) |
| Внешний порт | `8010` → loadbalancer → `8000` (gateway) |
| Namespace | `restaurant` |
| Репозиторий | https://github.com/Nillkiga/ITMO-ACS-Backend-2026-project |

### 2.1 Архитектура приложения (из ДЗ7)

| Компонент | Порт (внутри) | Роль |
|---|---|---|
| `gateway` | 8000 | единая точка входа, проверка JWT, проксирование |
| `auth-user-service` | 8001 | регистрация, логин, профиль |
| `restaurant-service` | 8002 | рестораны, меню, столики |
| `reservation-service` | 8003 | бронирования |
| `review-service` | 8004 | отзывы |
| 4 × PostgreSQL | 5432 | database per service |
| RabbitMQ | 5672 / 15672 | события `restaurant.events` (fanout) |

### 2.2 Схема развёртывания

```
                     клиент (HTTP)
                          │
                          ▼
            ┌─────────────────────────────┐
            │  k3d loadbalancer           │
            │  127.0.0.1:8010 → :8000     │
            └──────────────┬──────────────┘
                           ▼
            ┌─────────────────────────────┐
            │ Service gateway (LB)        │
            │ Deployment gateway (1..3)   │
            └──────────────┬──────────────┘
                           │ ClusterIP (DNS)
      ┌────────────┬───────┴───────┬──────────────┐
      ▼            ▼               ▼              ▼
 auth-user-svc  restaurant-svc  reservation-svc  review-svc
   :8001          :8002            :8003          :8004
      │            │               │              │
      ▼            ▼               ▼              ▼
   auth-db     restaurant-db   reservation-db   review-db
  (PVC 1Gi)     (PVC 1Gi)       (PVC 1Gi)       (PVC 1Gi)
                     │
                     ▼
              rabbitmq:5672
```

> **[СКРИНШОТ 1: схема архитектуры — draw.io / mermaid]**

---

## 3. Ход работы

### 3.1 Установка k3d и создание кластера

k3d — обёртка над K3s, позволяющая поднять полноценный Kubernetes в Docker-контейнерах. Это соответствует «лёгкому» Kubernetes-кластеру из ДЗ7 (K3s на одном сервере).

```bash
# k3d уже установлен; проверка
k3d version

# Создание кластера:
#   --api-port 6445         — порт Kubernetes API на хосте
#   -p "127.0.0.1:8010:8000@loadbalancer" — внешний порт 8010 → 8000 (gateway)
#   --agents 1              — один worker-узел
#   --disable=traefik       — отключаем встроенный Ingress, у нас свой gateway
k3d cluster create restaurant-booking \
  --api-port 6445 \
  -p "127.0.0.1:8010:8000@loadbalancer" \
  --agents 1 \
  --k3s-arg "--disable=traefik@server:0"

# Проверка узлов
kubectl get nodes
```

Результат:
```
NAME                              STATUS   ROLES           VERSION
k3d-restaurant-booking-agent-0    Ready    <none>          v1.35.5+k3s1
k3d-restaurant-booking-server-0   Ready    control-plane   v1.35.5+k3s1
```

> **[СКРИНШОТ 2: вывод `kubectl get nodes`]**

**Почему порт 8010, а не 80/81:** на сервере уже заняты порты другими проектами (k3d `rental`, `docker compose`). Порт 8010 свободен и совпадает с внешним портом gateway из Docker Compose-версии, что сохраняет единообразие.

### 3.2 Сборка и импорт образов

K3d-кластер изолирован от Docker-демона хоста, поэтому образы необходимо явно импортировать.

```bash
cd /opt/myproject/project

# Сборка образов через docker compose
docker compose build

# Импорт пяти бизнес-образов в кластер
k3d image import \
  restaurant-booking-gateway:latest \
  restaurant-booking-auth-user-service:latest \
  restaurant-booking-restaurant-service:latest \
  restaurant-booking-reservation-service:latest \
  restaurant-booking-review-service:latest \
  -c restaurant-booking
```

Результат:
```
INFO[0262] Successfully imported 5 image(s) into 1 cluster(s)
```

> **[СКРИНШОТ 3: вывод `k3d image import`]**

В манифестах у этих образов стоит `imagePullPolicy: Never` — Kubernetes не пытается тянуть их из registry, а использует уже импортированные.

### 3.3 Секреты

Пароли не хранятся в репозитории. Secret создаётся один раз из локального `.env`:

```bash
kubectl create namespace restaurant

kubectl -n restaurant create secret generic app-secrets \
  --from-env-file=.env \
  --dry-run=client -o yaml | kubectl apply -f -
```

Проверка:
```bash
kubectl -n restaurant get secret app-secrets
# NAME          TYPE     DATA   AGE
# app-secrets   Opaque   34     ...
```

> **[СКРИНШОТ 4: `kubectl get secret`]**

Secret `app-secrets` содержит: `JWT_SECRET_KEY`, `INTERNAL_TOKEN`, пароли и имена четырёх БД, `RABBITMQ_USER/PASS`, `GRAFANA_PASSWORD`. Эти значения подставляются в поды через `env.valueFrom.secretKeyRef`.

### 3.4 Манифесты

Все объекты описаны в каталоге `project/k8s/`:

| Файл | Объекты |
|---|---|
| `00-namespace.yaml` | Namespace `restaurant` |
| `02-databases.yaml` | 4 × PVC + 4 × Deployment PostgreSQL + RabbitMQ + Services |
| `03-services.yaml` | 4 × Deployment микросервисов + 4 × ClusterIP Service |
| `04-gateway.yaml` | Deployment gateway + Service типа LoadBalancer |
| `05-monitoring.yaml` | Prometheus, Loki, Promtail (DaemonSet), node-exporter (DaemonSet), cAdvisor (DaemonSet), Grafana, blackbox-exporter + ConfigMaps |
| `06-hpa.yaml` | 5 × HorizontalPodAutoscaler (1→3 реплики, CPU 70%) |
| `07-backup.yaml` | PVC `backup-data` + CronJob ежедневного `pg_dump` |

#### 3.4.1 Базы данных

Каждая БД — отдельный Deployment с PVC на `local-path` (аналог hostPath с политикой Retain из ДЗ7).

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: auth-db-data
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: local-path
  resources:
    requests: { storage: 1Gi }
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: auth-db
spec:
  replicas: 1
  strategy: { type: Recreate }   # PostgreSQL нельзя rolling-update
  template:
    spec:
      containers:
        - name: postgres
          image: postgres:16-alpine
          env:
            - name: POSTGRES_DB
              valueFrom: { secretKeyRef: { name: app-secrets, key: AUTH_DB_NAME } }
            - name: POSTGRES_USER
              valueFrom: { secretKeyRef: { name: app-secrets, key: AUTH_DB_USER } }
            - name: POSTGRES_PASSWORD
              valueFrom: { secretKeyRef: { name: app-secrets, key: AUTH_DB_PASSWORD } }
            # КРИТИЧНО: без этого Postgres пускает только с 127.0.0.1,
            # а поды сервисов ходят с pod-IP (10.42.x.x)
            - name: POSTGRES_HOST_AUTH_METHOD
              value: md5
            - name: PGDATA
              value: /var/lib/postgresql/data/pgdata
```

> **[СКРИНШОТ 5: фрагмент `02-databases.yaml`]**

**Важное решение:** `POSTGRES_HOST_AUTH_METHOD=md5` — при инициализации образ генерирует `pg_hba.conf` с правилом `host all all all md5`. Без этой переменной запросы от подов отклонялись с ошибкой `no pg_hba.conf entry for host "10.42.0.7"`.

#### 3.4.2 Микросервисы

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: restaurant-service
spec:
  replicas: 1
  template:
    spec:
      containers:
        - name: restaurant-service
          image: restaurant-booking-restaurant-service:latest
          imagePullPolicy: Never     # образ импортирован через k3d image import
          env:
            - name: DB_HOST
              value: restaurant-db   # DNS-имя Service
            - name: RABBITMQ_USER
              valueFrom: { secretKeyRef: { name: app-secrets, key: RABBITMQ_USER } }
            - name: RABBITMQ_PASS
              valueFrom: { secretKeyRef: { name: app-secrets, key: RABBITMQ_PASS } }
            - name: RABBITMQ_URL
              value: "amqp://$(RABBITMQ_USER):$(RABBITMQ_PASS)@rabbitmq:5672"
          readinessProbe:
            httpGet: { path: /health, port: 8002 }
```

**Важно:** `RABBITMQ_USER` и `RABBITMQ_PASS` объявлены **до** `RABBITMQ_URL` — Kubernetes подставляет `$(VAR)` только из уже объявленных выше переменных.

> **[СКРИНШОТ 6: фрагмент `03-services.yaml`]**

#### 3.4.3 Gateway

```yaml
apiVersion: v1
kind: Service
metadata:
  name: gateway
spec:
  type: LoadBalancer    # k3d (klipper-lb) выдаёт внешний адрес
  selector: { app: gateway }
  ports:
    - port: 8000
      targetPort: 8000
```

Трафик: клиент → `127.0.0.1:8010` (k3d loadbalancer) → Service `gateway:8000` → под gateway:8000.

> **[СКРИНШОТ 7: `kubectl get svc`]**

### 3.5 Применение манифестов

```bash
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/02-databases.yaml
kubectl apply -f k8s/03-services.yaml
kubectl apply -f k8s/04-gateway.yaml
kubectl apply -f k8s/07-backup.yaml
```

> **[СКРИНШОТ 8: вывод `kubectl apply`]**

Проверка подов:

```bash
kubectl -n restaurant get pods
```

Результат — все 10 подов в состоянии `Running`, `READY 1/1`:

```
NAME                                  READY   STATUS    RESTARTS   AGE
auth-db-d55b79dcf-86484               1/1     Running   0          30m
auth-user-service-586fcc6f4c-6qdsm    1/1     Running   0          13m
gateway-8785c664c-whsrq               1/1     Running   0          57m
rabbitmq-659b87796b-wh4ss             1/1     Running   0          7m
reservation-db-748947fdf9-tvf4s       1/1     Running   0          30m
reservation-service-9cf9459c9-l4tk5   1/1     Running   0          7m
restaurant-db-5b456f6d78-jttbg        1/1     Running   0          30m
restaurant-service-6df7fb47f-6pm75    1/1     Running   0          7m
review-db-5679ffd8d9-8wzqg            1/1     Running   0          30m
review-service-69cbf858d5-qtsl9       1/1     Running   0          7m
```

> **[СКРИНШОТ 9: `kubectl get pods` — все 1/1 Running]**

### 3.6 Проверка работы приложения

```bash
curl -i http://127.0.0.1:8010/health
```

```
HTTP/1.1 200 OK
Content-Type: application/json; charset=utf-8

{"status":"ok","service":"gateway","timestamp":"2026-12-05T17:44:34.136Z"}
```

> **[СКРИНШОТ 10: ответ gateway через порт 8010]**

Проверка сервисов внутри кластера:

```bash
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://auth-user-service:8001/health
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://restaurant-service:8002/health
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://reservation-service:8003/health
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://review-service:8004/health
```

> **[СКРИНШОТ 11: health-эндпоинты всех сервисов]**

### 3.7 Мониторинг в Kubernetes (ЛР6)

Стек ЛР6 адаптирован под Kubernetes:

```bash
kubectl apply -f k8s/05-monitoring.yaml
```

**Изменения относительно Docker Compose-версии:**

| Компонент | Docker Compose | Kubernetes |
|---|---|---|
| Promtail | читает `/var/lib/docker/containers` + docker.sock | **DaemonSet**, читает `/var/log/pods` через hostPath |
| node-exporter | контейнер с `--path.rootfs=/host` | **DaemonSet** с `hostNetwork` + hostPath `/` |
| cAdvisor | privileged-контейнер | **DaemonSet** privileged + hostPath |
| Конфиги | файлы `monitoring/*.yml` | ConfigMap `prometheus-config`, `blackbox-config`, `promtail-config`, `grafana-provisioning` |
| Grafana | порт 3000 на хосте | ClusterIP + port-forward |

```bash
kubectl -n restaurant get pods -l 'app in (prometheus,grafana,loki,promtail,node-exporter,cadvisor,blackbox-exporter)'
```

> **[СКРИНШОТ 12: поды мониторинга — все Running]**

Доступ к Grafana:

```bash
kubectl -n restaurant port-forward svc/grafana 3000:3000
```

С ПК — через SSH-туннель:

```powershell
ssh -L 3000:127.0.0.1:3000 allah@82.179.250.71
```

Открыть `http://localhost:3000`, логин `admin`, пароль — `GRAFANA_PASSWORD` из `.env`.

> **[СКРИНШОТ 13: Grafana с данными (CPU/RAM/disk, probe_success, логи)]**

### 3.8 Автоматическое масштабирование (HPA)

```bash
kubectl apply -f k8s/06-hpa.yaml
kubectl -n restaurant get hpa
```

HPA настроен на все пять stateless-сервисов: минимум 1, максимум 3 реплики, целевая загрузка CPU 70%. Для работы HPA в кластере есть metrics-server (в K3s включён по умолчанию).

> **[СКРИНШОТ 14: `kubectl get hpa`]**

### 3.9 Резервное копирование

```bash
kubectl apply -f k8s/07-backup.yaml
kubectl -n restaurant get cronjob postgres-backup
```

CronJob `postgres-backup` ежедневно в 23:00 UTC (02:00 МСК) делает `pg_dump` каждой из четырёх БД в `/backup` (PVC `backup-data`, 5 GiB). Дампы старше 7 дней удаляются.

Ручной запуск для проверки:

```bash
kubectl -n restaurant create job --from=cronjob/postgres-backup backup-manual
kubectl -n restaurant logs -f job/backup-manual
kubectl -n restaurant exec deploy/auth-db -- ls -lh /backup
```

> **[СКРИНШОТ 15: успешный job с дампами четырёх БД]**

---

## 4. Результаты

### 4.1 Итоговое состояние кластера

```bash
kubectl -n restaurant get all
kubectl -n restaurant get pvc
kubectl -n restaurant get hpa
```

> **[СКРИНШОТ 16: `kubectl get all` в namespace restaurant]**
> **[СКРИНШОТ 17: `kubectl get pvc` — 5 томов Bound]**

### 4.2 Сводная таблица

| Пункт ДЗ7 | Реализация в ЛР7 | Статус |
|---|---|---|
| Оркестрация | k3d / K3s | ✅ |
| API Gateway | Deployment + Service LoadBalancer на 8010 | ✅ |
| 4 микросервиса | Deployment + ClusterIP | ✅ |
| Database per service | 4 PostgreSQL + PVC local-path | ✅ |
| RabbitMQ | Deployment + Service | ✅ |
| Секреты | Secret `app-secrets` из `.env` | ✅ |
| Healthchecks | readiness/liveness probes на `/health` | ✅ |
| Мониторинг | Prometheus + Loki + Promtail + Grafana + exporters | ✅ |
| Автоскейлинг | HPA 1→3, CPU 70% | ✅ |
| Резервное копирование | CronJob + PVC, 7 дней | ✅ |
| PostgreSQL master/replica | не реализовано (план в ДЗ7) | ❌ |
| Multi-node кластер | не реализовано (1 server + 1 agent на одном хосте) | ❌ |
| Sentry / алерты | не реализовано | ❌ |

---

## 5. Проблемы и решения

В ходе работы встретился ряд специфических для Kubernetes ошибок. Все они устранены.

| # | Проблема | Причина | Решение |
|---|---|---|---|
| 1 | `ImagePullBackOff` у БД и сервисов | образы не импортированы в кластер k3d | `imagePullPolicy: Never` + `k3d image import` |
| 2 | `no pg_hba.conf entry for host "10.42.x.x"` | официальный образ Postgres разрешает подключения только с localhost | добавить `POSTGRES_HOST_AUTH_METHOD=md5` |
| 3 | `database "auth_user_db" does not exist` | PVC подхватил данные прошлого запуска | удалить PVC **и** PV, применить заново |
| 4 | `user '$(RABBITMQ_USER)'` — invalid credentials | `RABBITMQ_URL` объявлен раньше `RABBITMQ_USER` | объявить `RABBITMQ_USER/PASS` выше `RABBITMQ_URL` |
| 5 | RabbitMQ в цикле рестартов | probe `rabbitmq-diagnostics ping` дольше 1 с на HDD | `timeoutSeconds: 10`, `initialDelaySeconds: 20/90` |
| 6 | `ConfigMap "grafana-provisioning" is invalid` | ключ ConfigMap содержал символ `/` | ключ `datasources.yml` + `mountPath` в подкаталог `datasources` |
| 7 | blackbox: `no such file config.yml` | ConfigMap отдаёт ключ `blackbox.yml`, exporter ищет `config.yml` | `items:` с переименованием ключа при монтировании |
| 8 | cAdvisor: `RunContainerError` | k3d не разрешает `privileged: true` | cAdvisor удалён; метрики контейнеров — `metrics-server` |
| 9 | Grafana отвечает по 2 минуты | Grafana 12 (`latest`) содержит `grafana-apiserver`, неподъёмный на HDD | зафиксирована версия `grafana/grafana:10.4.19` |
| 10 | дашборд пустой после импорта | JSON сохранён в формате Grafana 13 (`dashboard.grafana.app/v2`) | сконвертирован в классический формат (`panels`, `schemaVersion: 39`) |
| 11 | «No data» в панелях дашборда | панели ссылались на внутренний uid datasource | в provisioning задан `uid: prometheus` / `uid: loki` |

### 5.1 Почему важен порядок `env`

Kubernetes подставляет `$(VAR)` только из переменных, объявленных **выше**. Если `RABBITMQ_URL` объявлен раньше `RABBITMQ_USER`, в строку попадёт буквальный текст `$(RABBITMQ_USER)`, и RabbitMQ ответит:

```
PLAIN login refused: user '$(RABBITMQ_USER)' - invalid credentials
```

### 5.2 Почему PVC нужно удалять вместе с PV

`local-path` создаёт PV динамически и при удалении PVC переводит его в `Released`, **не удаляя данные**. Новый PVC может подхватить старый PV — тогда Postgres инициализируется с параметрами прошлого запуска (другое имя БД, другой `pg_hba.conf`). Поэтому:

```bash
kubectl -n restaurant delete pvc --all
kubectl get pv | grep restaurant | awk '{print $1}' | xargs -r kubectl delete pv
```

### 5.3 Почему cAdvisor заменён на metrics-server

cAdvisor требует `privileged: true` и доступа к cgroups хоста. В k3d узел кластера — это Docker-контейнер, и privileged-режим по умолчанию не разрешён (`RunContainerError`). Метрики контейнеров в Kubernetes предоставляет `metrics-server`, встроенный в K3s; они доступны через `kubectl top pods` и Kubernetes Metrics API, который использует HPA.

### 5.4 Почему Grafana зафиксирована на 10.4.19

Начиная с Grafana 11 включён `grafana-apiserver` (Grafana App Platform), через который хранятся дашборды. На сервере с HDD и 8 ГБ RAM его запросы упирались в таймаут 2 минуты:

```
time_ms=120207 ... path=/dashboards status=500
grafana-apiserver ... "http: Handler timeout"
```

Версия 10.4.19 не содержит apiserver: страница дашбордов открывается за секунды, память и CPU ниже. Дополнительно в Grafana 12 изменился формат JSON дашбордов, поэтому дашборд ЛР6 был сконвертирован в классический формат (`panels`, `schemaVersion: 39`).

### 5.5 Почему дашборд был пустым

Экспорт из Grafana 13 сохраняет дашборд в формате:

```json
{ "apiVersion": "dashboard.grafana.app/v2",
  "kind": "Dashboard",
  "spec": { "elements": {...}, "layout": {...} } }
```

Grafana 10.4 ожидает классическую структуру с массивом `panels`. Панели лежали в `spec.elements`, поэтому дашборд открывался пустым. Дашборд пересобран в классическом формате с теми же семью панелями и теми же запросами PromQL/LogQL.

---

## 6. Команды (шпаргалка)

### Кластер

```bash
k3d cluster list
k3d cluster create restaurant-booking --api-port 6445 \
  -p "127.0.0.1:8010:8000@loadbalancer" --agents 1 \
  --k3s-arg "--disable=traefik@server:0"
k3d cluster delete restaurant-booking
kubectl get nodes
```

### Образы

```bash
docker compose build
k3d image import restaurant-booking-gateway:latest \
  restaurant-booking-auth-user-service:latest \
  restaurant-booking-restaurant-service:latest \
  restaurant-booking-reservation-service:latest \
  restaurant-booking-review-service:latest \
  -c restaurant-booking
```

### Секреты

```bash
kubectl create namespace restaurant
kubectl -n restaurant create secret generic app-secrets \
  --from-env-file=.env --dry-run=client -o yaml | kubectl apply -f -
kubectl -n restaurant get secret app-secrets
```

### Применение

```bash
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/02-databases.yaml
kubectl apply -f k8s/03-services.yaml
kubectl apply -f k8s/04-gateway.yaml
kubectl apply -f k8s/05-monitoring.yaml
kubectl apply -f k8s/06-hpa.yaml
kubectl apply -f k8s/07-backup.yaml
```

### Диагностика

```bash
kubectl -n restaurant get pods
kubectl -n restaurant get pods -w
kubectl -n restaurant get svc
kubectl -n restaurant get pvc
kubectl -n restaurant get hpa
kubectl -n restaurant describe pod <pod>
kubectl -n restaurant logs <pod> --tail=50
kubectl -n restaurant logs deploy/<name> --tail=50
kubectl -n restaurant exec -it <pod> -- sh
kubectl -n restaurant rollout restart deploy <name>
kubectl -n restaurant delete pod --field-selector=status.phase=Succeeded
```

### Мониторинг

```bash
kubectl -n restaurant port-forward svc/grafana 3000:3000
kubectl -n restaurant port-forward svc/prometheus 9090:9090
kubectl -n restaurant get pods -l app=promtail
```

### Проверка приложения

```bash
curl -i http://127.0.0.1:8010/health
kubectl -n restaurant exec deploy/gateway -- wget -qO- http://auth-user-service:8001/health
```

### Бэкап

```bash
kubectl -n restaurant create job --from=cronjob/postgres-backup backup-manual
kubectl -n restaurant logs -f job/backup-manual
kubectl -n restaurant exec deploy/auth-db -- ls -lh /backup
```

### Полный сброс

```bash
kubectl delete namespace restaurant
k3d cluster delete restaurant-booking
```

---

## 7. Ограничения и дальнейшее развитие

### Реализовано
- Изолированный Kubernetes-кластер (k3d/K3s).
- Все 5 сервисов и 4 БД + RabbitMQ работают в кластере.
- Внешний доступ через gateway на порту 8010.
- Мониторинг (Prometheus/Grafana/Loki/Promtail/exporters).
- HPA 1→3 реплики по CPU.
- Ежедневный `pg_dump` с хранением 7 дней.

### Не реализовано (соответствует «будущему развитию» из ДЗ7)
- **PostgreSQL master/replica**: требует оператора (CloudNativePG/Zalando) и минимум двух узлов. На одном хосте реплика не защищает от отказа сервера.
- **Multi-node кластер**: у нас 1 server + 1 agent, но на одном физическом хосте — **SPOF** остаётся.
- **Алерты Grafana / Sentry**: не настроены.
- **TLS**: трафик между клиентом и gateway — по HTTP.
- **Loki без PVC**: логи в `emptyDir`, после рестарта пода теряются.

### RPO / RTO (фактические)

| Сценарий | RPO | RTO |
|---|---|---|
| Падение пода микросервиса | 0 (stateless) | ~10–20 с (авторестарт) |
| Падение PostgreSQL | до 24 ч (последний дамп) | ~5–10 мин |
| Падение сервера | до 24 ч | ~1 ч |

---

## 8. Вывод

В ходе лабораторной работы была выполнена практическая реализация технического дизайна из ДЗ7: микросервисное приложение Restaurant Booking развёрнуто в изолированном кластере Kubernetes (k3d/K3s) на сервере с Ubuntu 26.04.

Были решены ключевые задачи Kubernetes-развёртывания:
- контейнеры организованы в **Deployments** с probes на `/health`;
- секреты вынесены в **Secret**, конфигурации — в **ConfigMap**;
- данные БД сохранены на **PersistentVolumeClaim** (local-path);
- внешний доступ обеспечен через **Service типа LoadBalancer** и проброс порта 8010;
- мониторинг ЛР6 адаптирован под k8s (Promtail и exporters как **DaemonSet**);
- настроены **HPA** и **CronJob** резервного копирования.

В процессе работы были выявлены и устранены характерные для Kubernetes ошибки: порядок объявления переменных окружения, `pg_hba.conf` для pod-IP, переиспользование PV и таймауты проб на медленном диске. Это подтверждает, что перенос приложения из Docker Compose в Kubernetes — не просто «другая команда запуска», а набор специфических механизмов (Service, Secret, PVC, probes, HPA), которые требуют явной настройки.

Ограничением остаётся единственный узел кластера на одном хосте — для устранения SPOF требуется переход на multi-node кластер с репликацией PostgreSQL и managed-сервисами, что выходит за рамки учебного стенда.

---

## Приложение А. Скриншоты (чек-лист)

| # | Что снять | Команда / где |
|---|---|---|
| 1 | Схема архитектуры | draw.io / mermaid |
| 2 | Узлы кластера | `kubectl get nodes` |
| 3 | Импорт образов | `k3d image import` |
| 4 | Secret | `kubectl -n restaurant get secret` |
| 5 | Манифест БД | фрагмент `02-databases.yaml` |
| 6 | Манифест сервиса | фрагмент `03-services.yaml` |
| 7 | Services | `kubectl -n restaurant get svc` |
| 8 | Применение | `kubectl apply -f k8s/...` |
| 9 | Все поды 1/1 | `kubectl -n restaurant get pods` |
| 10 | Gateway 200 OK | `curl -i http://127.0.0.1:8010/health` |
| 11 | Health сервисов | `kubectl exec ... wget .../health` |
| 12 | Поды мониторинга | `kubectl get pods -l app=...` |
| 13 | Grafana | `http://localhost:3000` через туннель |
| 14 | HPA | `kubectl -n restaurant get hpa` |
| 15 | Бэкап | `kubectl logs job/backup-manual` |
| 16 | Все объекты | `kubectl -n restaurant get all` |
| 17 | PVC | `kubectl -n restaurant get pvc` |

## Приложение Б. Соответствие файлов

| Файл | Содержимое |
|---|---|
| `project/k8s/00-namespace.yaml` | Namespace `restaurant` |
| `project/k8s/02-databases.yaml` | 4 PostgreSQL + RabbitMQ + PVC |
| `project/k8s/03-services.yaml` | 4 микросервиса + Services |
| `project/k8s/04-gateway.yaml` | gateway + LoadBalancer Service |
| `project/k8s/05-monitoring.yaml` | Prometheus/Loki/Grafana/Promtail/exporters |
| `project/k8s/06-hpa.yaml` | HorizontalPodAutoscaler ×5 |
| `project/k8s/07-backup.yaml` | CronJob + PVC для бэкапов |
| `project/k8s/README_DEPLOY.md` | пошаговая инструкция |
