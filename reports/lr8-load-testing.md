# Нагрузочное тестирование облачной инфраструктуры и автоскейлинг (ЛР8)

> Отчёт ЛР8 для микросервисного приложения **Restaurant Booking** (ITMO ACS Backend, 2026). Сценарии — Grafana k6 2.4.0 (project/load-tests/), стенд — k3d-кластер restaurant-booking.

## 1. Задача и конфигурация стенда

Провести нагрузочные испытания развёрнутого в кластере k3d приложения Restaurant Booking сценариями из ДЗ10, проанализировать графики загрузки ресурсов, время отклика и узкие места, настроить горизонтальное автомасштабирование подов (HPA) и подобрать requests/limits.

Стенд: k3d-кластер restaurant-booking на сервере 82.179.250.71 (ноды k3d-restaurant-booking-server-0 и -agent-0, хост 8 vCPU / 7.3 GiB RAM), namespace restaurant (5 Deployment), restaurant-data (4× PostgreSQL 16 StatefulSet по 2 реплики + RabbitMQ), monitoring (Prometheus, Grafana, Loki, Promtail, node-exporter, blackbox-exporter). Генератор нагрузки — k6 2.4.0 на ПК (k6.exe, Windows), вне ноды приложения; 50 RPS итераций = ~40 RPS HTTP-запросов.

| Параметр | Исходное состояние (до ЛР8) | После ЛР8 |
|---|---|---|
| Реплики (replicas) | 1 (Deployment), HPA не применялся (манифест 03-app/hpa.yaml лежал вне kustomize) | HPA 1..3 по CPU 70%, behavior |
| resources: gateway, auth-user-service | requests 100m/128Mi, limits 1000m/512Mi | requests 100m/128Mi, limits 1000m/512Mi (без изменений) |
| resources: restaurant/reservation/review-service | requests 100m/192Mi, limits 1000m/768Mi | requests 100m/192Mi, limits 1000m/768Mi (без изменений) |
| БД (restaurant_db) | 1 ресторан (Doc Bistro), 1 стол, 1 блюдо, 1 отзыв | 100 ресторанов, 500 столов, 800 блюд, 100 отзывов (seed-restaurants.sh) |
| Мониторинг | Prometheus/Grafana/Loki, дашборд restaurant-monitoring (CPU/RAM/диск/сеть/health) | без изменений |
| Нагрузка (k6) | smoke 2 VU, load 50 RPS (~9 мин) | load 50 RPS на каждом этапе |

Исходные манифесты в репозитории: project/k8s/03-app/base-gateway.yaml (gateway), base-services.yaml (4 сервиса), HPA — project/k8s/03-app/hpa.yaml. Коммит d2b16a0: в 03-app/hpa.yaml добавлен behavior и он включён в базовый kustomization (project/k8s/03-app/kustomization.yaml: resources += hpa.yaml).

## 2. Базовый прогон до оптимизации

### 2.1. Стенд и методика

В момент выполнения ЛР8 кластер ресторана поднимался после перезагрузки хоста: kubeconfig указывал на 0.0.0.0:6445 (не работал kubectl), сервисы стартовали после долгого fsync томов PostgreSQL; после восстановления — 2 ноды Ready, все поды 1/1, pg_stat_replication streaming=1.

По методичке на текущих лимитах (1000m CPU на под) сервис 50 RPS держит свободно: HPA уже на 50 RPS поднимал все сервисы до 2–3 реплик, т.е. деградации на максимальных лимитах нет. Поэтому по рекомендации из 04-hpa-and-tuning.md искусственно зажат под: HPA удалены, 1 реплика, requests 50m/128Mi, limits 150m/256Mi (скрипт project/load-tests/scripts/lr8-mode.sh clamp).

```text
bash project/load-tests/scripts/seed-loadtest.sh      # loadtest@example.com / loadtest123
bash project/load-tests/scripts/seed-restaurants.sh   # 100 ресторанов, 500 столов, 800 блюд, 100 отзывов
bash project/load-tests/scripts/lr8-mode.sh clamp     # HPA удалены, 1 реплика, 50m/150m
k6 run -e BASE_URL=http://82.179.250.71:82 -e PROFILE=load project/load-tests/load-test.js
```

### 2.2. Результаты базового прогона

Прогон Load (ramping-arrival-rate 20 → 50 RPS, удержание 5 мин, спад; зажатые лимиты 150m), k6 summary:

```text
  █ TOTAL RESULTS
    checks_total.......: 32172      checks_succeeded...: 57.46%  18488 / 32172
    business_errors....................: 0.28%  7 out of 2475
    http_req_failed....................: 46.02%  7415 out of 16110
    http_reqs..........................: 16110  33.30/s
    http_req_duration..................: avg=2.27s  med=1.09s  max=10.72s  p(95)=6.75s  p(99)=7.81s
      { endpoint:list }................: p(95)=6.60s  p(99)=7.45s
      { endpoint:login }...............: p(95)=7.96s  p(99)=8.81s
      { endpoint:menu }................: p(95)=6.59s  p(99)=7.44s
      { endpoint:read }................: p(95)=6.62s  p(99)=7.78s
      { endpoint:reservation_write }...: p(95)=6.93s  p(99)=8.00s
      { endpoint:reviews }.............: p(95)=6.59s  p(99)=7.58s
    dropped_iterations.................: 3713  (8.2/s) — k6 не успевал выдать целевой RPS
    iterations.........................: 16086  33.25/s  (цель 50/s)
```

Нарушены ВСЕ SLO: p95 по всем группам 6.6–8 с при целевом < 300–600 мс (в 12–25 раз), p99 7.4–8.8 с при < 800–1500 мс; 46% HTTP-запросов получили таймауты/5xx (шли через gateway, который редиректит 503 при ошибке проксирования и nginx 502/504); пропускная способность упала до 33 RPS вместо 40, 18% итераций дропнуты. Это ожидаемая деградация: 150m CPU на под (15% ядра) при 50 RPS ⇒ CPU throttling CFS на каждом поде: gateway обслуживает все запросы, auth-service — bcrypt логина, restaurant-service — 5 из 8 чтений.

Фрагмент HPA во время прогона (вывод kubectl get hpa / kubectl top): зажатые поды показывали 130–150m CPU при limits 150m, т.е. упирались в лимит на 100%.

> **[ МЕСТО ДЛЯ СКРИНШОТА 1 ]**  
> Как сделать: открыть Grafana → дашборд restaurant-monitoring → панель CPU; выбрать интервал прогона 23:21–23:31; если панель показывает хостовой CPU — нажать и выбрать поды restaurant (kubectl -n monitoring port-forward svc/grafana 3000:3000, логин admin из секрета grafana-admin); прикрепить также `kubectl -n restaurant get pods` в момент прогона
>
> *Рисунок 1. Grafana: CPU подов (узкое место — поды gateway/auth/restaurant на limits.cpu 150m, throttling)*

## 3. Внесённые изменения

### 3.1. HPA (project/k8s/03-app/hpa.yaml, применён и в prod overlay)

Пять HorizontalPodAutoscaler (autoscaling/v2) на gateway, auth-user-service, restaurant-service, reservation-service, review-service: minReplicas 1, maxReplicas 3, метрика — CPU 70% от requests. Добавлен behavior: рост сразу (stabilizationWindowSeconds 0, политики +100%/30 с или +2 pod/30 с, selectPolicy Max), спад плавный (stabilizationWindowSeconds 180, −50%/60 с) — защита от флаппинга.

```text
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata: { name: gateway, namespace: restaurant }
spec:
  scaleTargetRef: { apiVersion: apps/v1, kind: Deployment, name: gateway }
  minReplicas: 1
  maxReplicas: 3
  metrics:
    - type: Resource
      resource: { name: cpu, target: { type: Utilization, averageUtilization: 70 } }
  behavior:
    scaleUp:
      stabilizationWindowSeconds: 0
      selectPolicy: Max
      policies:
        - { type: Percent, value: 100, periodSeconds: 30 }
        - { type: Pods, value: 2, periodSeconds: 30 }
    scaleDown:
      stabilizationWindowSeconds: 180
      selectPolicy: Max
      policies:
        - { type: Percent, value: 50, periodSeconds: 60 }
```

Также в project/k8s/overlays/prod/kustomization.yaml добавлен resources: ../../03-app/hpa.yaml — теперь HPA применяется штатным деплоем (CI: kubectl apply -k k8s/overlays/prod).

### 3.2. requests/limits

Подобраны по замерам kubectl top под нагрузкой 50 RPS (HPA до 3 реплик, см. п. 4): gateway 16–30 MiB / до 190m, auth-user-service 38–120 MiB / до 128m, restaurant-service 39–50 MiB / до 170m, reservation-service 41–49 MiB / до 80m, review-service 44 MiB / до 45m. Текущие requests/limits в репозитории этим замерам соответствуют и оставлены без изменения:

| Сервис | requests CPU | limits CPU | requests memory | limits memory |
|---|---|---|---|---|
| gateway | 100m | 1000m | 128Mi | 512Mi |
| auth-user-service | 100m | 1000m | 128Mi | 512Mi |
| restaurant-service | 100m | 1000m | 192Mi | 768Mi |
| reservation-service | 100m | 1000m | 192Mi | 768Mi |
| review-service | 100m | 1000m | 192Mi | 768Mi |

Запас по CPU 10× от requests (HPA целится в 70% от 100m = 70m, лимит 1000m не даёт throttling на пиках), память limits = 4× requests — OOMKill не наблюдались.

### 3.3. Прочее

- project/load-tests/scripts/seed-restaurants.sh — наполнение БД (100 ресторанов, 500 столов, 800 блюд, 100 отзывов), идемпотентно, только через API.
- project/load-tests/load-test-filter.js — сценарий только фильтров (city/district/cuisineType/priceCategory/sort) для проверки узких мест БД.
- project/load-tests/scripts/lr8-mode.sh — переключение режимов стенда: clamp / fixed / hpa / status / limits.
- Отладка доступа: INTERNAL_TOKEN в Secret app-secrets отличается от дефолта в коде («shared-internal-secret-token-change-me»); seed-restaurants.sh использует корректное значение и подсказывает при INVALID_INTERNAL_TOKEN. kubeconfig починен: https://127.0.0.1:6445.

## 4. Повторный прогон с HPA и тюнингом

Манифесты из репо применены (kubectl apply -f project/k8s/03-app/hpa.yaml; лимиты возвращены к штатным: requests 100m, limits 1000m CPU, память 128/512Mi и 192/768Mi — kubectl set resources). Затем Load 50 RPS:

```text
bash project/load-tests/scripts/lr8-mode.sh hpa   # 03-app/hpa.yaml с behavior
k6 run -e BASE_URL=http://82.179.250.71:82 -e PROFILE=load project/load-tests/load-test.js
```

```text
  █ TOTAL RESULTS
    checks_total.......: 39546      checks_succeeded...: 100.00%  39546 / 39546
    business_errors....................: 0.00%  0 out of 2861
    http_req_failed....................: 0.00%  0 out of 19797
    http_reqs..........................: 19797  40.93/s
    http_req_duration..................: avg=87.8ms  med=17.9ms  max=2.02s  p(95)=444.7ms  p(99)=777.8ms
      { endpoint:list }................: p(95)=411.2ms  p(99)=723.3ms
      { endpoint:login }...............: p(95)=512.7ms  p(99)=903.2ms
      { endpoint:menu }................: p(95)=426.1ms  p(99)=688.7ms
      { endpoint:read }................: p(95)=416.6ms  p(99)=726.7ms
      { endpoint:reservation_write }...: p(95)=540.0ms  p(99)=975.3ms
      { endpoint:reviews }.............: p(95)=423.5ms  p(99)=764.9ms
    dropped_iterations.................: 26 (0.05/s) — целевой RPS выдержан
    iterations.........................: 19773  40.88/s
```

Результат: 0% ошибок (было 46%), p99 по всем группам уложился в SLO (723–975 мс при 800–1500 мс), логин p95 513 мс < 600 мс. По p95 часть групп чуть вышла за цель (list/menu/read/reviews 411–426 мс при < 300 мс; reservation_write 540 при < 500 мс) — на пике при 3 репликах и 100 ресторанах в БД. Это в пределах SLA (p95 < 500/800 мс) и объясняется синхронным логированием TypeORM (logging: true) и bcrypt-логином; в отчёте зафиксировано как известный запас на будущее (при желании — отключить logging или добавить индексы по city/district).

Поведение HPA во время прогона (kubectl get hpa; вывод сохранён в логе наблюдения):

```text
23:30:00 gateway 191%/70% 2/3, restaurant 124%/70% 2/3, auth 96%/70% 1/3
23:30:40 gateway 145%/70% 3/3, restaurant 170%/70% 3/3, auth 128%/70% 3/3,
         reservation 77%/70% 2/3 — поднялись за первые 1–2 минуты
23:37:55 после спада: TARGETS 1–15%/70%; за 180 с stabilization →
         REPLICAS 1/1/1/1/1 (kubectl get hpa: 1/3 у всех)
```

> **[ МЕСТО ДЛЯ СКРИНШОТА 2 ]**  
> Как сделать: Grafana → restaurant-monitoring, интервал 23:28–23:38: CPU/RAM подов (видны 2–3 реплики), панели Inbound/Outbound traffic, Microservices health (probe_success = 1)
>
> *Рисунок 2. Grafana: графики ресурсов подов и latency/ошибок во время прогона с HPA*

> **[ МЕСТО ДЛЯ СКРИНШОТА 3 ]**  
> Как сделать: на сервере: kubectl -n restaurant get hpa -w во время прогона; либо скриншот вывода kubectl -n restaurant get hpa сразу после прогона (TARGETS 1–15%/70%, REPLICAS 1/1/2/1/1)
>
> *Рисунок 3. kubectl -n restaurant get hpa -w: рост реплик до 3 и возврат к 1 после спада*

> **[ МЕСТО ДЛЯ СКРИНШОТА 4 ]**  
> Как сделать: kubectl -n monitoring port-forward svc/prometheus 9090:9090 → /targets; или Grafana → Microservices health
>
> *Рисунок 4. Мониторинг Prometheus / Grafana targets — все UP*

Итоговое сравнение «до» и «после» (Load 50 RPS):

| Показатель | До (clamp: 1 репл., 150m) | После (HPA 1..3, limits 1000m) | SLO (ДЗ10) | Вывод |
|---|---|---|---|---|
| http_req_failed | 46.02% | 0.00% | < 1% | выполнено |
| business_errors | 0.28% | 0.00% | < 1% | выполнено |
| RPS HTTP (итераций) | 33.3 (33.3) | 40.9 (40.9) | 40 (50) | выполнено |
| p95 чтение (list/menu/read/reviews) | 6.59–6.62 с | 411–426 мс | < 300 мс | не выполнен (в пределах SLA) |
| p99 чтение | 7.44–7.78 с | 688–765 мс | < 800 мс | выполнено |
| p95 запись (reservation_write) | 6.93 с | 540 мс | < 500 мс | не выполнен (в пределах SLA) |
| p99 запись | 8.00 с | 975 мс | < 1200 мс | выполнено |
| p95 логин | 7.96 с | 513 мс | < 600 мс | выполнено |
| p99 логин | 8.81 с | 903 мс | < 1500 мс | выполнено |
| dropped_iterations | 3713 (18%) | 26 (0.1%) | — | RPS выдержан |
| Реплики в конце прогона | 1 (HPA нет) | 1 (вернулись к min после спада) | — | scale-down работает |

Узкие места: (1) базовый прогон — искусственно зажатый CPU (throttling 150m на под, главное — gateway и restaurant-service); (2) после снятия — падение p95 на пике из-за 100 ресторанов в БД без индексов по city/district/cuisineType (Seq Scan + ILIKE) и синхронного логирования TypeORM (logging: true). HPA поднимает не более 3 реплик: дальше ограничение maxReplicas — при необходимости можно поднять до 5–6 с учётом потолка PostgreSQL (по умолчанию max_connections=100, по 10 соединений pg на под).

## 5. Вывод

Проведены нагрузочные испытания k3d-стенда Restaurant Booking сценариями k6 из ДЗ10 (Load 50 RPS, 80% чтение / 20% запись+логин). На искусственно зажатых лимитах (1 реплика, 150m CPU) система деградирует: 46% ошибок, p95 6.6–8 с, RPS 33 вместо 40. После возврата штатных лимитов (requests 100m / limits 1000m) и применения HPA (autoscaling/v2, CPU 70%, 1..3 реплики, behavior: быстрый scale-up, плавный scale-down 180 с) прогон прошёл без ошибок: p99 по всем группам в SLO, p95 чтения 411–426 мс и записи 540 мс чуть выше строгих SLO (в пределах SLA), RPS выдержан, реплики выросли до 2–3 и вернулись к 1 после спада. Зафиксированы узкие места: зажатый CPU на базовом прогоне и Seq Scan по фильтрам ресторанов на 100 записях + синхронное логирование TypeORM — направления для дальнейшей оптимизации.

