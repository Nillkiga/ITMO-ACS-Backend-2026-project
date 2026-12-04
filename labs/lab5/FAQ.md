# FAQ — ЛР5 Ansible на учебной ВМ

## Где запускается Ansible?

На учебной Ubuntu ВМ `192.168.31.250`, локально. Используйте `inventory/vm-local.yml`. Inventory `hosts.yml` указывает на отдельный сервер; `make ping` по умолчанию использует именно его, поэтому не является проверкой ВМ.

## Какие параметры ВМ?

- ОС: Ubuntu 26.04.1 LTS x86_64;
- пользователь: `allah`;
- SSH: порт 22;
- проект: `/opt/ITMO-ACS-Backend-2026-A`.

Эти значения относятся к учебной ВМ. Не переносите их автоматически на другой сервер.

## Как проверить inventory?

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab5
ansible-inventory -i inventory/vm-local.yml --host vm
```

Убедитесь, что `ansible_connection` равен `local`. Для playbook переменные явно подключаются из `group_vars/all.yml`.

## Что делает проверка `--check --diff`?

Она симулирует предполагаемые изменения, но не применяет их. Не все задачи установки пакетов и запуска сервисов корректно моделируются без изменений; результат check-mode не заменяет реальный запуск.

## Можно ли многократно запускать setup?

Playbook рассчитан на идемпотентное повторное применение. Но перед каждым запуском проверяйте inventory, переменные и доступ по SSH, особенно если меняются UFW или SSH.

## Что происходит с Git checkout?

Ansible использует существующий checkout `/opt/ITMO-ACS-Backend-2026-A` без `git pull`. Clone допустим только в пустой каталог. Непустой каталог без `.git` не должен перезаписываться.

## Что происходит с `.env`?

`.env` создаётся вручную владельцем проекта по пути `/opt/ITMO-ACS-Backend-2026-A/labs/lab3/.env`. Ansible не копирует `.env.example`, не выводит секреты и не перезаписывает файл. Рекомендуемые владелец и права: `allah:allah`, `0600`. Не коммитьте `.env` и не отправляйте его содержимое.

## Почему `docker` может отвечать `permission denied`?

Пользователю нужно членство в группе `docker`, а после его добавления — новая login-сессия:

```bash
id
getent group docker
exit
```

Затем подключитесь по SSH заново и повторите `docker ps`. Доступ к группе `docker` даёт широкие привилегии, близкие к root.

## Почему `make ping` сообщает `No route to host`?

Потому что Makefile использует `inventory/hosts.yml`, который адресует сервер `192.168.31.41`, а не ВМ. Для локального теста выполняйте команду с `inventory/vm-local.yml`; не меняйте удалённый inventory, если не собираетесь настраивать сервер.

## Как проверить службы и firewall?

```bash
systemctl is-active docker nginx fail2ban
sudo ufw status verbose
docker --version
docker compose version
```

В UFW для текущей ВМ должны быть разрешены SSH 22/tcp, HTTP 80/tcp, HTTPS 443/tcp и Nginx 82/tcp. Проверьте SSH-разрешение до включения или изменения firewall.

## Почему `curl http://localhost:82` может вернуть 502?

502 означает, что Nginx ответил, но не получил корректный ответ от upstream. Сначала проверьте gateway:

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose ps gateway
docker compose logs --tail=100 gateway
curl -i http://127.0.0.1:8010/health
sudo nginx -t
```

Успешный `healthcheck.sh` не доказывает корректность reverse proxy: это отдельная проверка.

## Как запускать приложение?

`setup.yml` настраивает ОС и службы, но Compose запускается отдельно:

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose config
docker compose up -d
docker compose ps
./scripts/healthcheck.sh
```

## Как получить доступ к Grafana?

Grafana опубликована на loopback ВМ. Создайте SSH-туннель со своего компьютера:

```powershell
ssh -L 3000:127.0.0.1:3000 -p 22 allah@192.168.31.250
```

Откройте `http://localhost:3000`. Учётные данные определяются локальным `.env`; пароль не включайте в отчёт.

## Что проверять для отчёта?

Сохраните фактические подтверждения: inventory, полный успешный запуск playbook с `failed=0`, статус служб/UFW, `docker compose ps`, healthcheck и проверку Nginx. Если Nginx возвращает 502, устраните проблему или укажите её как ограничение; не называйте reverse proxy работающим без проверки.
