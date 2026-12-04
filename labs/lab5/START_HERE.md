# ЛР5 — с чего начать

Этот файл относится к учебной ВМ `192.168.31.250` с Ubuntu 26.04.1. Ansible запускается на самой ВМ локально. Для неё используйте `inventory/vm-local.yml`, не `inventory/hosts.yml`: последний направлен на отдельный сервер.

## 1. Подключиться и проверить окружение

С компьютера:

```powershell
ssh -p 22 allah@192.168.31.250
```

На ВМ:

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab5
ansible --version
ansible-inventory -i inventory/vm-local.yml --host vm
```

Проверьте, что inventory показывает `ansible_connection: local`, а переменные playbook соответствуют ВМ: пользователь `allah`, каталог `/opt/ITMO-ACS-Backend-2026-A`, SSH 22 и Nginx 82.

## 2. Проверить и применить Ansible

```bash
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --syntax-check
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --check --diff
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml
```

Перед реальным запуском убедитесь, что UFW разрешает SSH на 22/tcp. Не применяйте этот локальный inventory к удалённому серверу.

## 3. Проверить настройки ВМ

```bash
systemctl is-active docker nginx fail2ban
docker --version
docker compose version
sudo ufw status verbose
id
```

Если Ansible добавил `allah` в группу `docker`, переподключитесь по SSH, чтобы изменения групп вступили в силу.

## 4. Создать `.env` и запустить приложение

Создайте и заполните `/opt/ITMO-ACS-Backend-2026-A/labs/lab3/.env` самостоятельно. Ansible его не создаёт; не используйте значения-заглушки из `.env.example`. Установите владельца `allah:allah` и права `600`. Секреты не включайте в Git и не отправляйте в чат.

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose config
docker compose up -d
docker compose ps
./scripts/healthcheck.sh
```

Запуск Compose выполняется отдельно от `setup.yml`. Успешный healthcheck не подтверждает работу Nginx reverse proxy: отдельно проверяйте `curl -i http://localhost:82`. Во время текущей проверки этот запрос вернул `502 Bad Gateway`.

## 5. Доступ к сервисам

- Приложение через Nginx: `http://192.168.31.250:82`, если доступно сетевое подключение к ВМ.
- Grafana опубликована только на loopback ВМ. С компьютера откройте туннель:

```powershell
ssh -L 3000:127.0.0.1:3000 -p 22 allah@192.168.31.250
```

Затем откройте `http://localhost:3000`. Пароль определяется конфигурацией `.env`.

## Скриншоты для отчёта

1. Inventory и дерево `labs/lab5`.
2. Полный успешный вывод Ansible с `failed=0`.
3. Состояние служб и правила UFW.
4. `docker compose ps` и успешный healthcheck.
5. Проверка Nginx и приложения. Если остаётся 502, не подписывайте скриншот как успешный доступ.

## Важно

- Не используйте `make ping` для проверки ВМ: Makefile по умолчанию использует `inventory/hosts.yml` и проверяет удалённый сервер.
- `--check --diff` симулирует изменения и не заменяет реальный запуск.
- Не указывайте в отчёте или Git пароли, токены, приватные ключи и `.env`.
