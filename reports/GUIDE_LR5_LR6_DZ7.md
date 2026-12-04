# Методичка: ЛР5, ЛР6 и ДЗ7 — от теории к защите

> Учебный конспект по 2-му семестру курса «Расширенный курс по бэкенд-разработке в среде Node.JS» (ИТМО).
> Проект: **приложение для бронирования столиков в ресторанах** (микросервисы на Node.js/TypeScript, Express, TypeORM, PostgreSQL, RabbitMQ).
> Всё, что описано ниже, проверено на реальном проекте из репозитория `Nillkiga/ITMO-ACS-Backend-2026-project`.

---

## 0. Оглавление

1. [Карта курса и место наших работ](#1-карта-курса-и-место-наших-работ)
2. [Теория: как устроено наше приложение](#2-теория-как-устроено-наше-приложение)
3. [ЛР5. Ansible: автоматизация настройки ВМ](#3-лр5-ansible-автоматизация-настройки-вм)
4. [ЛР6. Мониторинг и Observability](#4-лр6-мониторинг-и-observability)
5. [ДЗ7. Технический дизайн облачной инфраструктуры](#5-дз7-технический-дизайн-облачной-инфраструктуры)
6. [Сквозная практика: деплой, CI/CD и разбор реальных грабель](#6-сквозная-практика-деплой-cicd-и-разбор-реальных-грабель)
7. [Шпаргалка команд](#7-шпаргалка-команд)
8. [Чек-листы и шаблоны отчётов](#8-чек-листы-и-шаблоны-отчётов)
9. [Глоссарий](#9-глоссарий)

---

## 1. Карта курса и место наших работ

Второй семестр курса — про **инфраструктуру, автоматизацию и облака**. Логическая цепочка такая:

```
ЛР4  Развернуть вручную на сервере + nginx как reverse proxy
 │
 ├── ДЗ6  Автоматизировать этот деплой через CI/CD (GitHub Actions)
 │
 ├── ЛР5  Автоматизировать настройку самой ВМ (Ansible)   ← наша работа
 │
 ├── ЛР6  Смотреть, что происходит с приложением (Grafana/Prometheus/Loki)  ← наша работа
 │
 └── ДЗ7  Спроектировать, как это жило бы в облаке (Kubernetes)  ← наша работа
```

Смысл: сначала всё делаем руками (ЛР4), потом **повторяемо** (ЛР5, ДЗ6), потом **наблюдаемо** (ЛР6), потом **масштабируемо** (ДЗ7 → ЛР7 → ДЗ8 → ЛР8).

| Работа | Что сдаём | Где смотреть в репозитории |
|---|---|---|
| ЛР4 | Отчёт о ручном деплое + nginx | `reports/` |
| ДЗ6 | `.github/workflows/deploy.yml` + отчёт | `.github/workflows/` |
| **ЛР5** | Ansible-роли, плейбуки, инвентарь + отчёт | `project/roles/`, `project/playbooks/`, `project/inventory/` |
| **ЛР6** | Grafana-дашборд, Prometheus, Loki + отчёт | `project/monitoring/` |
| **ДЗ7** | Технический дизайн облака (документ) + отчёт | `reports/` |

### Правила сдачи (важно!)

Формат загрузки работ:
```
{ГРУППА}/{ФИО}/{TASK_TYPE}/{TASK_TYPE}{НОМЕР}/{TASK_TYPE}{НОМЕР}_{ФИО}_{ГРУППА}.pdf
```
Пример для ЛР5 группы БР1.1:
```
БР1.1/Иванов Иван/labs/lab5/ЛР5_Иванов Иван_БР1.1.pdf
```
Дополнительные файлы — в ту же папку. Коммиты — по [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) (`feat:`, `fix:`, `docs:`, `ci:` и т.п.). Сдаётся через **Pull Request**.

---

## 2. Теория: как устроено наше приложение

Без понимания этого не защитить ни ЛР5, ни ЛР6, ни ДЗ7 — все три про инфраструктуру *вокруг* приложения.

### 2.1 Микросервисная архитектура

Четыре бизнес-сервиса + один gateway:

| Сервис | Порт (внутри) | Ответственность | БД |
|---|---|---|---|
| `gateway` | 8000 | единая точка входа, JWT-проверка, проксирование | — |
| `auth-user-service` | 8001 | регистрация, логин, JWT, профиль | `auth_db` |
| `restaurant-service` | 8002 | рестораны, меню, фото, столики | `restaurant_db` |
| `reservation-service` | 8003 | бронирования | `reservation_db` |
| `review-service` | 8004 | отзывы | `review_db` |

Каждый сервис — отдельный Node.js-процесс со своим `Dockerfile`, своей БД и своим жизненным циклом. Общение:
- **синхронное** — HTTP между сервисами (`AUTH_USER_SERVICE_URL`, `RESTAURANT_SERVICE_URL`) и через gateway;
- **асинхронное** — RabbitMQ (exchange `restaurant.events`, тип `fanout`): restaurant-service публикует события, reservation/review подписываются.

Почему так: сервисы можно масштабировать и деплоить независимо, у каждого своя схема данных (принцип **database per service**).

### 2.2 Docker и Docker Compose

**Docker** упаковывает приложение с зависимостями в образ — одинаково работает везде.

Ключевые понятия:
- **Образ (image)** — неизменяемый «слепок»: ОС + зависимости + код.
- **Контейнер** — запущенный экземпляр образа.
- **Слой (layer)** — каждая инструкция `Dockerfile` создаёт слой; слои кэшируются. Поэтому `COPY package*.json` идёт *до* `COPY . .` — чтобы `npm install` не пересобирался при изменении кода.
- **Том (volume)** — постоянное хранилище вне жизненного цикла контейнера. У нас именованные тома `auth_db_data` и т.д. — данные БД переживают `docker compose down`.

**Docker Compose** описывает многоконтейнерное приложение в одном YAML. Что используем:

```yaml
services:
  auth-db:
    image: postgres:16-alpine
    healthcheck:                       # Compose знает, когда БД готова
      test: ["CMD-SHELL", "pg_isready -U ..."]
    volumes:
      - auth_db_data:/var/lib/postgresql/data

  auth-user-service:
    build: { context: ./services/auth-user-service }
    depends_on:
      auth-db: { condition: service_healthy }   # стартует только после healthy
    ports:
      - "127.0.0.1:${AUTH_USER_HOST_PORT:-8011}:8001"  # только на loopback
    networks: [internal]
```

Три важные детали из нашего compose:

1. **`127.0.0.1:...` в `ports`** — сервис доступен только на самой машине. Снаружи — только через nginx. Это базовая гигиена: БД и админки не торчат в интернет.
2. **`healthcheck` + `depends_on: condition: service_healthy`** — решает гонку «приложение стартовало раньше БД».
3. **`${VAR:?сообщение}`** — если переменная не задана, Compose падает с этим сообщением. Так мы ловим забытый `.env`.

**`.env`** — секреты и порты, **не коммитится** (в `.gitignore`). В репозитории лежит только `.env.example` (шаблон) и `.env.ci` (фиктивные значения для CI).

### 2.3 Nginx как reverse proxy

Nginx принимает внешний трафик и проксирует на `127.0.0.1:8010` (gateway):

```nginx
upstream backend { server 127.0.0.1:8010; keepalive 32; }

server {
    listen 82;
    location / {
        proxy_pass http://backend;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

Зачем: единая точка входа, TLS-терминация, кэширование, скрытие внутренней топологии, один порт наружу вместо пяти.

### 2.4 JWT и internal-токен

- **JWT** (access token) — клиент получает после логина, шлёт в `Authorization: Bearer <token>`. Gateway проверяет подпись `JWT_SECRET_KEY` и прокидывает `X-User-Id` вниз.
- **`INTERNAL_TOKEN`** — общий секрет для служебных вызовов между сервисами (`/internal/v1/...`), чтобы клиент не мог дёргать внутренние эндпоинты.

### 2.5 Типичная структура сервиса

```
services/restaurant-service/
├── Dockerfile
├── package.json
├── tsconfig.json
└── src/
    ├── app.ts                 # точка входа: DataSource, RabbitMQ, listen
    ├── config/
    │   ├── settings.ts        # чтение env, дефолты
    │   └── data-source.ts     # TypeORM DataSource
    ├── controllers/           # HTTP-слой (routing-controllers)
    ├── models/                # сущности TypeORM
    ├── middlewares/           # auth, internal-auth
    ├── services/              # клиенты к другим сервисам
    └── rabbitmq.ts            # publish/subscribe
```

Жизненный цикл `app.ts`:
1. подключиться к БД (`dataSource.initialize()`);
2. подключиться к RabbitMQ;
3. только потом `server.listen()`.

Именно из-за шага 2 приложение не отвечает, пока RabbitMQ недоступен — это пригодится в [разделе 6.3](#63-разбор-реальных-грабель).

---

## 3. ЛР5. Ansible: автоматизация настройки ВМ

### 3.1 Задание

> Разработать и настроить конфигурацию Ansible для автоматизации процесса настройки виртуальных машин; написать Ansible-плейбуки для автоматической установки системных пакетов, настройки окружения и запуска сервисов.

### 3.2 Зачем это нужно (теория)

Ручная настройка сервера (ЛР4) — это 20 команд, которые легко забыть, перепутать или повторить с ошибкой. Проблема называется **configuration drift**: серверы, настроенные руками, со временем расходятся.

Три парадигмы, которые надо знать и уметь различить:

| Подход | Что делает | Пример |
|---|---|---|
| **Imperative / script** | «выполни команды по порядку» | bash-скрипт |
| **Declarative / config management** | «приведи систему к этому состоянию» | **Ansible**, Puppet, Chef |
| **Immutable infrastructure** | «не чини сервер, замени его» | Docker, Packer, Kubernetes |

Ansible — **декларативный и идемпотентный**: задача «nginx установлен» выполнится один раз, повторный запуск ничего не сломает. Это ключевое отличие от скрипта.

Ansible работает **без агента**: подключается по SSH, копирует Python-модуль, выполняет, удаляет.

### 3.3 Ключевые понятия

```
inventory/       — какие машины настраиваем (hosts, группы, переменные подключения)
group_vars/      — переменные для групп хостов
host_vars/       — переменные для конкретного хоста
playbooks/       — «сценарии»: какие роли применить к каким хостам
roles/           — переиспользуемые блоки: tasks/, defaults/, handlers/, templates/
ansible.cfg      — настройки Ansible по умолчанию (инвентарь, become, ssh)
```

- **Inventory** — список хостов. У нас два: `inventory/hosts.yml` (удалённый сервер) и `inventory/vm-local.yml` (локальная ВМ через `ansible_connection: local`).
- **Role** — папка с задачами. Стандартная структура:
  - `tasks/main.yml` — что делать;
  - `defaults/main.yml` — переменные по умолчанию (легко переопределить);
  - `handlers/main.yml` — действия по событию (`notify: Reload Nginx`);
  - `templates/*.j2` — Jinja2-шаблоны конфигов.
- **Handler** — задача, которая выполняется только если её кто-то `notify`-нул и только **в конце** плейбука (один раз, даже если notify был 5 раз).
- **`become`** — повышение привилегий (`sudo`).
- **`--check`** — dry-run, показывает, что изменилось бы. **`--diff`** — показывает diff.

### 3.4 Архитектура нашей конфигурации

```
project/
├── ansible.cfg
├── inventory/
│   ├── hosts.yml          # production: удалённый сервер
│   └── vm-local.yml       # локальная ВМ (ansible_connection: local)
├── group_vars/all.yml     # app_dir, app_repo, порты nginx, ssh, ufw, fail2ban
├── playbooks/
│   ├── setup.yml          # полная настройка: common → security → docker → nginx → app
│   ├── quick-setup.yml    # только docker + nginx
│   ├── deploy.yml         # git pull + docker compose up
│   ├── update.yml         # apt upgrade + reboot при необходимости
│   └── healthcheck.yml    # проверка контейнеров
├── roles/
│   ├── common/            # timezone, locale, apt update/upgrade, пакеты, пользователь, каталог
│   ├── security/          # sshd hardening, UFW, fail2ban
│   ├── docker/            # установка Docker CE + compose plugin, daemon.json, группа docker
│   ├── nginx/             # установка, nginx.conf.j2, app.conf.j2, logrotate
│   └── app/               # clone/pull репозитория, права скриптов, override-файл
├── Makefile               # make ping / setup / deploy / check
├── bootstrap.sh           # первичный запуск: galaxy install + ping + setup
├── requirements.yml       # коллекции: community.general, community.docker, ansible.posix
└── test.sh                # syntax-check всех плейбуков
```

`playbooks/setup.yml` — главный:

```yaml
- name: Setup production server
  hosts: production
  vars_files: [../group_vars/all.yml]
  become: true
  roles:
    - { role: common,   tags: [common, base] }
    - { role: security, tags: [security] }
    - { role: docker,   tags: [docker] }
    - { role: nginx,    tags: [nginx, web] }
    - { role: app,      tags: [app, application] }
```

Теги позволяют запускать часть: `--tags docker`, `--tags nginx`.

### 3.5 Что делает каждая роль

**common** — база:
- `timezone: Europe/Moscow`, `locale_gen: en_US.UTF-8`;
- `apt upgrade: dist` + `autoremove`;
- установка `common_packages` (git, curl, ufw, fail2ban, htop, ...);
- создание пользователя `allah` и группы, добавление в `sudo`;
- создание `app_dir = /opt/myproject/project` с правильным владельцем;
- `hostname`, `/etc/hosts`, sysctl (`vm.swappiness=10` и др.).

**security** — закрываем сервер:
- backup `sshd_config`, затем `lineinfile` по regexp: `Port`, `PermitRootLogin no`, `PasswordAuthentication`, `MaxAuthTries`, `X11Forwarding no`;
- UFW: default deny incoming / allow outgoing, правила из `ufw_rules` (22, 80, 443, 82), `state: enabled`;
- fail2ban: `jail.local` из шаблона, jails для sshd и nginx.

> ⚠️ `validate: '/usr/sbin/sshd -t -f %s'` — если конфиг сломан, Ansible не применит его и сервер не потеряет SSH. Всегда так делайте.

**docker** — установка Docker:
- проверка `docker --version`, если уже есть — пропуск установки;
- удаление старых `docker.io`, `containerd`, `runc`;
- GPG-ключ, репозиторий, `docker-ce`, `docker-ce-cli`, `containerd.io`, `buildx`, `compose-plugin`;
- `/etc/docker/daemon.json` с ротацией логов (`max-size: 10m`, `max-file: 3`) — **без этого логи забивают диск**;
- добавление пользователя в группу `docker`.

**nginx** — reverse proxy:
- установка, запуск, удаление `sites-enabled/default`;
- `nginx.conf.j2` — глобальные настройки, gzip, security headers;
- `app.conf.j2` — upstream на `127.0.0.1:8010`, `listen 82`;
- `validate: 'nginx -t -c %s'`, handler `Reload Nginx`;
- logrotate.

**app** — работа с репозиторием:
- проверка, что `app_dir` — git checkout;
- отказ клонировать поверх непустого каталога без `.git` (защита от затирания);
- clone **только** если каталог пуст;
- `chmod +x` скриптам, каталог `logs/`, ownership.

### 3.6 Идемпотентность на практике

```yaml
- name: Install Nginx
  apt:
    name: nginx
    state: present        # ← не "run apt install", а "nginx должен быть present"
```

Первый запуск: `changed`. Второй: `ok`. Это и есть идемпотентность. Если задача меняет файл — используется `template`/`copy`, а не `shell`.

**Anti-pattern:** `shell: echo ... >> file` — при повторном запуске добавит строку ещё раз. Правильно — `lineinfile` с `regexp`.

### 3.7 Порядок выполнения ЛР5

```bash
cd project
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
ansible-galaxy collection install -r requirements.yml

# проверить подключение
ansible all -i inventory/hosts.yml -m ping

# dry-run
ansible-playbook -i inventory/hosts.yml playbooks/setup.yml --check --diff

# применить
ansible-playbook -i inventory/hosts.yml playbooks/setup.yml

# повторно — должны быть только "ok", без "changed"
```

Для локальной ВМ: заменить `-i inventory/hosts.yml` на `-i inventory/vm-local.yml`.

### 3.8 Грабли ЛР5 (и как мы их прошли)

| Проблема | Причина | Решение |
|---|---|---|
| Роли применяют `deploy`/`/opt/app` | `group_vars/all.yml` не подхватился | `vars_files: [../group_vars/all.yml]` в плейбуке |
| `make ping` не работает | Makefile использует `hosts.yml` (удалённый сервер) | для ВМ — `-i inventory/vm-local.yml` |
| `.env` пропал после деплоя | его нет в git | Ansible не создаёт `.env`, готовим отдельно, права `0600` |
| `ansible-playbook: command not found` | нет venv | `python3 -m venv .venv` |
| Clone падает на непустом каталоге | защита в роли `app` | очистить каталог или сделать git checkout |

### 3.9 Что приложить к отчёту ЛР5

1. Схему: inventory → playbook → roles.
2. `ansible-playbook --check --diff` (вывод).
3. Реальный прогон `setup.yml` с `changed`/`ok`.
4. **Повторный** прогон — доказательство идемпотентности (`changed=0`).
5. `ansible-inventory --list`, `systemctl status nginx docker`.
6. Скриншот работающего приложения через nginx.

---

## 4. ЛР6. Мониторинг и Observability

### 4.1 Задание

> Настроить сервис мониторинга микросервисов средствами Grafana. Дашборд должен покрывать:
> 1. общее потребление CPU, disk, RAM, Network на ВМ;
> 2. healthcheck всех микросервисов;
> 3. просмотр логов со всех контейнеров на ВМ.
>
> Доп. задание: alert на healthcheck через почту (+2), self-hosted Sentry (+4) / облачный (+2).

### 4.2 Теория: три столпа observability

| Столп | Что это | Наш инструмент |
|---|---|---|
| **Metrics** (метрики) | числа во времени: CPU 40%, RPS 120 | Prometheus + node-exporter + cAdvisor |
| **Logs** (логи) | текстовые события | Loki + Promtail |
| **Traces** (трейсы) | путь одного запроса через сервисы | (не делаем в ЛР6) |

Разница metrics vs logs: метрики дёшевы и агрегируемы, логи детальны и дороги. Метрики отвечают «что», логи — «почему».

**Pull vs push:** Prometheus **сам опрашивает** (scrape) endpoints `/metrics` каждые N секунд. Это его принципиальное отличие от push-систем (StatsD, InfluxDB).

**Модель данных Prometheus:** `metric_name{label1="v1", label2="v2"} value timestamp`. Labels — измерения. Пример: `node_cpu_seconds_total{cpu="0", mode="idle"}`.

**PromQL** — язык запросов. Основное:
- `rate(node_cpu_seconds_total{mode!="idle"}[5m])` — скорость роста счётчика за 5 минут;
- `100 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100` — % загрузки CPU;
- `node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes * 100` — свободная RAM %;
- `probe_success{job="service-health"}` — 1 = сервис отвечает 200, 0 = нет.

### 4.3 Архитектура нашего стека

```
                 ┌─────────────┐
   scrape ──────►│ Prometheus  │◄──── datasource ────┐
                 └──────┬──────┘                     │
                        │ scrape                     │
        ┌───────────────┼───────────────┐            │
        ▼               ▼               ▼            │
  node-exporter     cAdvisor     blackbox-exporter   │
   (ОС ВМ)        (контейнеры)   (HTTP /health)      │
                                                    │
                 ┌─────────────┐                    │
   push ────────►│    Loki     │◄──── datasource ───┤
                 └──────┬──────┘                     │
                        │ push                       │
                 ┌─────────────┐                     │
                 │  Promtail   │  читает /var/lib/docker/containers
                 └─────────────┘                     │
                                                    ▼
                                              ┌──────────┐
                                              │ Grafana  │
                                              └──────────┘
```

Компоненты:

| Компонент | Роль | Что даёт |
|---|---|---|
| **Prometheus** | TSDB + scraper | хранит метрики, выполняет PromQL |
| **node-exporter** | exporter | метрики ОС: CPU, RAM, диск, сеть |
| **cAdvisor** | exporter | метрики Docker-контейнеров: CPU/RAM/сеть на контейнер |
| **blackbox-exporter** | prober | HTTP-проверки `/health`, `probe_success` |
| **Loki** | log store | хранит логи, индексирует только labels (дёшево) |
| **Promtail** | log shipper | читает логи контейнеров, шлёт в Loki |
| **Grafana** | UI | дашборды, Explore, алерты |

Ключевая идея Loki: **индексируются только labels**, а не текст лога. Поэтому LogQL сначала фильтрует по labels (`{container="gateway"}`), потом ищет по тексту (`|= "error"`).

### 4.4 Конфигурация

**`monitoring/prometheus.yml`** — три типа job'ов:

```yaml
scrape_configs:
  - job_name: 'prometheus'          # сам себя
  - job_name: 'node-exporter'       # ОС
    static_configs: [{ targets: ['node-exporter:9100'] }]
  - job_name: 'cadvisor'
    static_configs: [{ targets: ['cadvisor:8080'] }]
  - job_name: 'service-health'      # HTTP health через blackbox
    metrics_path: /probe
    params: { module: [http_health] }
    static_configs:
      - targets: ['http://gateway:8000/health', 'http://auth-user-service:8001/health', ...]
    relabel_configs:                # подменяем target на blackbox-exporter
      - source_labels: [__address__]
        target_label: __param_target
      - source_labels: [__param_target]
        target_label: instance
      - target_label: __address__
        replacement: blackbox-exporter:9115
```

**Как работает blackbox-relabel:** Prometheus scrape'ит не сам сервис, а `blackbox-exporter:9115/probe?target=<url>`. `__param_target` подставляет URL, `instance` сохраняет его для легенды.

**`monitoring/blackbox.yml`:**
```yaml
modules:
  http_health:
    prober: http
    timeout: 5s
    http:
      preferred_ip_protocol: ip4
      valid_status_codes: [200]
```

**`monitoring/promtail-config.yml`** — discovery контейнеров через Docker socket:
```yaml
scrape_configs:
  - job_name: docker
    docker_sd_configs:
      - host: unix:///var/run/docker.sock
    relabel_configs:
      - source_labels: ['__meta_docker_container_name']
        regex: '/(.*)'
        target_label: 'container'
      - source_labels: ['__meta_docker_container_label_com_docker_compose_service']
        target_label: 'service'
```

**Grafana provisioning** — datasources создаются автоматически при старте (`grafana/provisioning/datasources/datasources.yml`): Prometheus (`isDefault: true`) и Loki.

### 4.5 Дашборд (что должно быть на панелях)

**Ряд 1 — ресурсы ВМ (node-exporter):**

| Панель | PromQL |
|---|---|
| CPU % | `100 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100` |
| RAM available % | `node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes * 100` |
| Disk free % | `node_filesystem_avail_bytes{fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes{...} * 100` |
| Network RX/TX | `rate(node_network_receive_bytes_total[5m])` / `..._transmit_bytes_total` |

**Ряд 2 — healthcheck:**

| Панель | PromQL |
|---|---|
| Все сервисы UP | `probe_success{job="service-health"}` (Stat, порог: 1 = зелёный) |
| Число доступных | `sum(probe_success{job="service-health"})` |
| Время ответа | `probe_duration_seconds{job="service-health"}` |

**Ряд 3 — логи (Loki):**

| Панель | LogQL |
|---|---|
| Все логи | `{container=~".+"}` |
| Логи конкретного сервиса | `{service="restaurant-service"}` |
| Только ошибки | `{container=~".+"} \|= "error"` |
| Rate ошибок | `sum(rate({container=~".+"} \|= "error" [5m]))` |

**Ряд 4 — контейнеры (cAdvisor):**
`rate(container_cpu_usage_seconds_total{name=~".+"}[5m])`, `container_memory_usage_bytes`.

### 4.6 Алерты (доп. задание, +2)

Минимальный alert в Grafana:
- Query: `probe_success{job="service-health"} < 1`
- Condition: `for: 2m`
- Contact point: Email (SMTP в `grafana.ini`: `[smtp] enabled = true`, `host`, `user`, `password`, `from_address`).

Альтернатива — Alertmanager в Prometheus (правила в `rules.yml`, `alertmanager.yml`).

### 4.7 Sentry (доп. задание, +2/+4)

**Sentry** — трекинг исключений и производительности. self-hosted: `docker compose` из `getsentry/self-hosted`, затем `@sentry/node` в сервисе:
```ts
import * as Sentry from '@sentry/node';
Sentry.init({ dsn: process.env.SENTRY_DSN, tracesSampleRate: 1.0 });
```
Cloud — `sentry.io`, бесплатный тариф.

### 4.8 Грабли ЛР6 (наши реальные)

| Симптом | Причина | Решение |
|---|---|---|
| `probe_success` всегда 0 | Prometheus scrape'ил `/metrics`, а у сервисов только `/health` | blackbox-exporter |
| Targets DOWN | сервис не в сети `internal` | `networks: [internal]` |
| Нет логов в Loki | Promtail без доступа к socket | `-v /var/run/docker.sock:/var/run/docker.sock:ro` |
| Grafana пустая | datasource не provisioned | `provisioning/datasources/datasources.yml` |
| Всё тормозит | cAdvisor ест 2 ГБ | `docker compose stop cadvisor` или лимиты |

### 4.9 Что приложить к отчёту ЛР6

1. Схему стека (как выше).
2. Скриншот Prometheus `/targets` — все UP.
3. JSON дашборда (Share → Export).
4. Скриншоты панелей: CPU/RAM/disk/network, `probe_success`, логи.
5. Демонстрация алерта (остановить сервис → панель красная → письмо).
6. `docker compose ps` для monitoring-контейнеров.

---

## 5. ДЗ7. Технический дизайн облачной инфраструктуры

### 5.1 Задание

> Разработать технический дизайн облачной инфраструктуры (архитектурные решения, облачные ресурсы, сетевая связность, отказоустойчивость) для микросервисного веб-приложения.

Это **документ**, а не код. Код будет в ЛР7 (реализация) и ДЗ8 (CI/CD для облака). Но дизайн должен быть реалистичным — его же потом разворачивать.

### 5.2 Что должно быть в дизайне

| Раздел | Вопросы, на которые отвечаем |
|---|---|
| **Контекст** | что за приложение, какие сервисы, кто пользователи |
| **Архитектура** | диаграмма компонентов, потоки данных |
| **Облачные ресурсы** | compute, managed DB, managed MQ, storage, LB, DNS |
| **Сетевая связность** | VPC, подсети, security groups, ingress/egress |
| **Отказоустойчивость** | зоны, реплики, RPO/RTO, graceful degradation |
| **Масштабирование** | HPA, вертикальное/горизонтальное, stateless |
| **Безопасность** | секреты, TLS, IAM, least privilege |
| **Наблюдаемость** | метрики, логи, трейсы, алерты |
| **Стоимость** | оценка, что можно выключить |
| **CI/CD** | как доставляется код |

### 5.3 Теория: облачные модели

**IaaS / PaaS / SaaS / FaaS:**

| Модель | Вы управляете | Пример |
|---|---|---|
| IaaS | ОС и выше | VM в Yandex Compute |
| PaaS | только код | Managed Kubernetes, App Service |
| FaaS | только функцию | Yandex Cloud Functions, AWS Lambda |
| SaaS | ничем | Sentry Cloud, Grafana Cloud |

**Managed vs self-hosted:** Managed PostgreSQL — вы не администрируете бэкапы, патчи, failover. Это главный аргумент для облака в курсовом проекте.

**Stateless vs stateful:** stateless-сервисы (наш gateway, auth, restaurant) легко масштабируются и перезапускаются. Stateful (БД, RabbitMQ) — требуют persistent volumes и особого обращения. В дизайне это разделяется: stateless → Deployment + HPA, stateful → StatefulSet или managed-сервис.

### 5.4 Эталонный дизайн для нашего проекта

**Целевая платформа:** Managed Kubernetes (Yandex Managed Kubernetes, AWS EKS, GKE) — соответствует ЛР7.

```
                    ┌──────────────── Internet ────────────────┐
                    │                                          │
              ┌─────▼──────┐        ┌──────────────────┐      │
              │ Cloud LB   │        │  Ingress (nginx) │      │
              │ (L7, TLS)  │───────►│  TLS termination │      │
              └────────────┘        └────────┬─────────┘      │
                                             │                │
        ┌────────────────────────────────────┼────────────────┐
        │  Kubernetes cluster (2-3 zones)    │                │
        │                          ┌─────────▼────────┐       │
        │                          │ gateway (Deploy) │       │
        │                          │ HPA 2..6         │       │
        │                          └─────────┬────────┘       │
        │        ┌───────────────┬───────────┼───────────┐     │
        │        ▼               ▼           ▼           ▼     │
        │  auth-user-svc  restaurant-svc  reservation  review  │
        │  (Deploy, HPA)  (Deploy, HPA)   (Deploy)   (Deploy)  │
        │        │               │           │           │     │
        └────────┼───────────────┼───────────┼───────────┼─────┘
                 ▼               ▼           ▼           ▼
          ┌───────────┐   ┌───────────┐  ┌────────┐ ┌────────┐
          │ Managed   │   │ Managed   │  │ Managed│ │ Managed│
          │ PG auth   │   │ PG rest   │  │ PG res │ │ PG rev │
          └───────────┘   └───────────┘  └────────┘ └────────┘
                 │
                 └──► Managed RabbitMQ (или self-hosted StatefulSet)
```

**Решения и обоснования:**

| Решение | Почему |
|---|---|
| Managed Kubernetes | соответствует требованию ЛР7, HPA «из коробки» |
| Cloud LB + Ingress | TLS, один вход, health checks на уровне LB |
| Отдельная Managed PG на сервис | database per service, managed бэкапы/failover |
| Stateless Deployments + HPA | горизонтальное масштабирование под нагрузку |
| Managed RabbitMQ | не администрировать кластер очередей |
| Secrets в K8s Secret / Vault | не хранить в git |
| Prometheus + Grafana в кластере | ЛР6-стек переезжает в облако |
| Object Storage для фото | не тащить картинки через pod |

**Отказоустойчивость:**
- поды в 2–3 зонах (`topologySpreadConstraints`);
- `PodDisruptionBudget` (минимум 1 под);
- `livenessProbe`/`readinessProbe` на `/health`;
- `resource requests/limits` — иначе HPA не работает корректно;
- RPO/RTO: managed PG — PITR, RPO ≈ 5 мин; приложение stateless — RTO ≈ время рестарта.

**Безопасность:** NetworkPolicy (default deny), RBAC, отдельные ServiceAccount, TLS везде, секреты только через Secret/Vault, `runAsNonRoot`.

### 5.5 Отчёт ДЗ7

Структура документа (8–12 страниц):
1. Титул, цель.
2. Контекст и требования (SLA: 99.9%, p95 < 300 мс).
3. Диаграмма архитектуры (draw.io / mermaid).
4. Таблица ресурсов с обоснованием.
5. Сетевая схема.
6. Отказоустойчивость и RPO/RTO.
7. Масштабирование (HPA, метрики).
8. Безопасность.
9. Наблюдаемость.
10. Стоимость (таблица с ценами провайдера).
11. CI/CD (ссылка на ДЗ6/ДЗ8).
12. Риски и ограничения.

---

## 6. Сквозная практика: деплой, CI/CD и разбор реальных грабель

Этот раздел связывает ЛР5, ЛР6 и ДЗ7 — и объясняет проблемы, которые мы реально встретили.

### 6.1 Как устроен наш CI/CD (ДЗ6, но нужен для контекста)

`.github/workflows/deploy.yml`, три джобы:

```
push в main
   │
   ├── check   : docker compose --env-file .env.ci config --quiet
   ├── build   : docker compose --env-file .env.ci build --pull
   └── deploy  : appleboy/ssh-action → cd /opt/myproject → git reset --hard → docker compose up -d
         └── healthcheck : ./scripts/healthcheck.sh
```

Секреты репозитория: `SSH_HOST`, `SSH_PORT`, `SSH_USER`, `SSH_KEY`, `SSH_KNOWN_HOSTS`.

### 6.2 Ключевые грабли деплоя (и правильные решения)

**1. `.env` нет в репозитории — и не должно быть.**

`docker compose` без `.env` падает на `${AUTH_DB_PASSWORD:?Задай ...}`. Решение: `.env` лежит на сервере, Ansible его не создаёт и не перезаписывает.

**2. `git reset --hard origin/main` не удаляет файлы, созданные вручную.**

Если на сервере остались старые каталоги — они останутся. Поэтому в `roles/app` есть защита от клонирования в непустой каталог.

**3. `healthcheck.sh` проверял не те порты.**

В compose на хост публикуются `AUTH_USER_HOST_PORT` (может отличаться от внутреннего 8001). Правильная проверка — **внутри контейнера** по внутреннему порту:

```bash
docker compose exec -T auth-user-service node -e "fetch('http://127.0.0.1:8001/')..."
```

Это не зависит от того, какие порты опубликованы.

**4. Сервис падает, если RabbitMQ разорвал соединение.**

Было: `amqplib` без `connection.on('error')` → необработанное `ECONNRESET` → `throw e` → контейнер умирает.

Стало:
```ts
conn.on('error', (err) => console.error('RabbitMQ connection error:', err.message));
conn.on('close', () => { channel = null; connection = null; scheduleReconnect(); });
channel.on('error', (err) => console.error('RabbitMQ channel error:', err.message));
```
и reconnect с задержкой. Урок: **любое сетевое соединение в долгоживущем процессе обязано иметь обработчик ошибок**.

**5. `/health` vs `/`.**

У сервисов `HealthController` отдаёт `/health`, а gateway — свой. `healthcheck.sh` проверяет `/` без `-f`, поэтому 404 считается успехом — сервис жив, если ответил вообще. Это надо понимать, а не считать багом.

**6. Swap и память.**

7 ГБ RAM, k3s + cAdvisor + двойной мониторинг → 2 ГБ в swap → сервисы отвечают с таймаутом. Урок: `cadvisor` тяжёлый, `docker compose stop cadvisor` освобождает ~2 ГБ; `sudo systemctl stop k3s`, если не нужен.

**7. SSH: приватный vs публичный ключ.**

`SSH_KEY` — **приватный** ключ целиком (`-----BEGIN OPENSSH PRIVATE KEY-----` … `-----END ...-----`). Его публичная пара — в `~/.ssh/authorized_keys` сервера. `SSH_KNOWN_HOSTS` — публичный ключ хоста (`82.179.250.71 ssh-ed25519 AAAAC3...`), не fingerprint `SHA256:...`.

### 6.3 Разбор реальных грабель

| Симптом | Диагноз | Фикс |
|---|---|---|
| `unable to authenticate` | в `SSH_KEY` публичный ключ | приватный ключ целиком |
| `known_hosts` unexpected input | `appleboy/ssh-action@v1.2.0` не принимает `known_hosts` | убрать или `fingerprint` |
| `curl: (28) timed out` | сервер в swap | остановить k3s/cadvisor |
| `ECONNRESET` → сервис упал | нет обработчика в amqplib | `on('error'/'close')` + reconnect |
| healthcheck FAILED при Up | проверка не того порта | `docker compose exec` |
| `probe_success = 0` | нет `/metrics` | blackbox-exporter |
| `pull access denied` | нет `docker login` | логин в registry |

### 6.4 Как воспроизвести всё с нуля

```bash
# 1. сервер
sudo rm -rf /opt/myproject
sudo mkdir -p /opt/myproject && sudo chown allah:allah /opt/myproject
git clone https://github.com/Nillkiga/ITMO-ACS-Backend-2026-project.git /opt/myproject

# 2. .env (руками)
scp .env allah@<host>:/opt/myproject/project/.env
ssh allah@<host> "chmod 600 /opt/myproject/project/.env"

# 3. первый запуск
ssh allah@<host> "cd /opt/myproject/project && docker compose up -d"
ssh allah@<host> "cd /opt/myproject/project && ./scripts/healthcheck.sh"

# 4. Ansible
cd /opt/myproject/project
ansible-galaxy collection install -r requirements.yml
ansible-playbook -i inventory/hosts.yml playbooks/setup.yml

# 5. мониторинг
# Grafana: ssh -L 3000:127.0.0.1:3000 allah@<host>
```

---

## 7. Шпаргалка команд

### Docker

```bash
docker compose up -d --build          # поднять/пересобрать
docker compose ps                     # статус
docker compose logs -f --tail=100 svc # логи
docker compose exec -T svc sh         # зайти в контейнер
docker compose restart svc            # перезапустить
docker compose down                   # остановить (тома остаются)
docker compose down -v                # + удалить тома (!! данные)
docker stats --no-stream              # ресурсы
docker system df && docker system prune -af   # почистить
```

### Ansible

```bash
ansible all -i inventory/hosts.yml -m ping
ansible-playbook -i inventory/hosts.yml playbooks/setup.yml --check --diff
ansible-playbook -i inventory/hosts.yml playbooks/setup.yml --tags docker
ansible-inventory -i inventory/hosts.yml --list
ansible-playbook ... -vvv              # подробный вывод
```

### Monitoring

```bash
curl -s localhost:9090/api/v1/targets | jq '.data.activeTargets[] | {job:.labels.job, health}'
curl -sG localhost:9090/api/v1/query --data-urlencode 'query=probe_success{job="service-health"}' | jq
curl -s localhost:3100/loki/api/v1/labels | jq
ssh -L 3000:127.0.0.1:3000 allah@<host>   # Grafana через туннель
```

### SSH

```bash
ssh-keygen -t ed25519 -C "deploy" -f ~/.ssh/deploy_key -N ""
ssh-copy-id -i ~/.ssh/deploy_key.pub user@host
ssh -i ~/.ssh/deploy_key user@host "echo OK"
ssh-keyscan -p 22 host                  # может не работать со старым клиентом
cat /etc/ssh/ssh_host_ed25519_key.pub   # надёжный способ
```

---

## 8. Чек-листы и шаблоны отчётов

### Чек-лист ЛР5

- [ ] `ansible.cfg`, `inventory/`, `group_vars/all.yml`
- [ ] роли: common, security, docker, nginx, app
- [ ] `playbooks/setup.yml` + `vars_files`
- [ ] `--check --diff` прошёл
- [ ] реальный прогон: все задачи `ok`/`changed`
- [ ] повторный прогон: `changed=0` (идемпотентность)
- [ ] скриншоты: nginx работает, приложение доступно
- [ ] отчёт по шаблону + PDF по маске

### Чек-лист ЛР6

- [ ] Prometheus + node-exporter + cAdvisor + blackbox
- [ ] Loki + Promtail
- [ ] Grafana datasources provisioned
- [ ] дашборд: CPU/RAM/disk/network
- [ ] дашборд: `probe_success` по всем сервисам
- [ ] дашборд: логи контейнеров (LogQL)
- [ ] демонстрация DOWN → UP
- [ ] (доп.) email alert / Sentry
- [ ] отчёт по шаблону

### Чек-лист ДЗ7

- [ ] контекст и требования (SLA/SLO)
- [ ] диаграмма архитектуры
- [ ] таблица облачных ресурсов с обоснованием
- [ ] сетевая схема (VPC, подсети, SG)
- [ ] отказоустойчивость + RPO/RTO
- [ ] масштабирование (HPA)
- [ ] безопасность (секреты, TLS, IAM)
- [ ] наблюдаемость
- [ ] стоимость
- [ ] CI/CD
- [ ] риски

### Шаблон отчёта (общий)

```
1. Титульный лист
2. Цель работы
3. Исходные данные (репозиторий, версии, стенд)
4. Ход работы (по шагам, с командами)
5. Результаты (скриншоты, вывод команд)
6. Проблемы и решения
7. Выводы
8. Приложения (конфиги, ссылки)
```

---

## 9. Глоссарий

| Термин | Определение |
|---|---|
| **Idempotency** | повторный запуск не меняет результат |
| **Declarative** | описываем «что», а не «как» |
| **Reverse proxy** | сервер, принимающий запросы и переадресующий внутренним |
| **Ingress** | правило входа в K8s-кластер (аналог nginx-конфига) |
| **HPA** | Horizontal Pod Autoscaler, масштабирует число подов |
| **Probe** | проверка живости (`livenessProbe`) / готовности (`readinessProbe`) |
| **Scrape** | опрос метрик Prometheus'ом |
| **TSDB** | time-series database |
| **Label** | измерение метрики / индекс логов |
| **RPO** | сколько данных можно потерять |
| **RTO** | сколько времени допустим простой |
| **SLO/SLA** | целевой / гарантированный уровень сервиса |
| **Drift** | расхождение фактической конфигурации с описанной |
| **Stateless** | сервис не хранит состояние между запросами |
| **Managed service** | облачный сервис, которым управляет провайдер |
| **Observability** | способность понять состояние системы по её выходам (metrics/logs/traces) |
| **Fanout exchange** | RabbitMQ: сообщение копируется всем очередям |
| **Blackbox probing** | проверка доступности снаружи, а не внутренних метрик |

---

## Приложение А. Ссылки

- Ansible: https://docs.ansible.com/
- GitHub Actions: https://docs.github.com/en/actions
- Prometheus: https://prometheus.io/docs/
- Grafana: https://grafana.com/docs/
- Loki: https://grafana.com/docs/loki/latest/
- Kubernetes: https://kubernetes.io/docs/
- Sentry: https://docs.sentry.io/
- Conventional Commits: https://www.conventionalcommits.org/en/v1.0.0/
- Репозиторий проекта: https://github.com/Nillkiga/ITMO-ACS-Backend-2026-project

## Приложение Б. Соответствие работ и файлов

| Работа | Файлы |
|---|---|
| ЛР5 | `project/ansible.cfg`, `project/inventory/`, `project/group_vars/`, `project/playbooks/`, `project/roles/` |
| ЛР6 | `project/monitoring/`, `project/docker-compose.yaml` (сервисы мониторинга) |
| ДЗ7 | документ в `reports/` |
| ДЗ6 | `.github/workflows/deploy.yml` |
