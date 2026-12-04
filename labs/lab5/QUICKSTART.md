# ЛР5 — краткий запуск на учебной ВМ

Инструкция относится к вашей ВМ Ubuntu `192.168.31.250` и запуску Ansible **на самой ВМ**. Она не предназначена для удалённого сервера.

## Перед запуском

Подключитесь к ВМ и перейдите в проект:

```bash
ssh -p 22 allah@192.168.31.250
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab5
```

Проверьте адрес назначения. Для ВМ используется только `inventory/vm-local.yml`; `inventory/hosts.yml` указывает на отдельный сервер.

```bash
ansible-inventory -i inventory/vm-local.yml --host vm
```

Проверьте в выводе `app_dir`, `app_repo`, `app_user`, `nginx_port` и `ssh_port`. Переменные для playbook загружаются из `group_vars/all.yml`.

Рабочий `.env` создаётся вручную: `/opt/ITMO-ACS-Backend-2026-A/labs/lab3/.env`. Не копируйте в него шаблонные `secret`/`PORT`. Не включайте `.env` в Git и не присылайте его содержимое. Рекомендуемые права — `allah:allah`, `0600`.

## Проверка и применение

```bash
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --syntax-check
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --check --diff
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml
```

Check-mode — предварительная симуляция и может не проверить запуск сервисов, которые ещё не установлены. Для реального применения SSH оставлен на порту 22; перед запуском убедитесь, что UFW разрешает этот порт.

Успешный полный запуск Ansible подтверждает настройку системы, но не означает, что микросервисы уже запущены или что reverse proxy проверен.

## Проверка после Ansible

```bash
systemctl is-active docker nginx fail2ban
docker --version
docker compose version
sudo ufw status verbose
id
ls -l /opt/ITMO-ACS-Backend-2026-A/labs/lab3/.env
ls -l /opt/ITMO-ACS-Backend-2026-A/labs/lab3/scripts/healthcheck.sh
```

Если `allah` добавлен в группу `docker`, закройте SSH-сессию и подключитесь заново, чтобы получить новые групповые права.

## Запуск приложения отдельно

Ansible `setup.yml` подготавливает окружение, но не запускает Docker Compose:

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose config
docker compose up -d
docker compose ps
./scripts/healthcheck.sh
```

Healthcheck скрипта и доступность приложения через Nginx — отдельные проверки. В ходе текущей проверки healthcheck пяти сервисов прошёл, но `curl http://localhost:82` ранее вернул `502`; не считайте проксирование подтверждённым, пока отдельно не проверите его.

## Сеть и доступ

- SSH: `192.168.31.250:22`.
- Nginx: порт 82 ВМ. Внешняя доступность зависит от режима сети VirtualBox и проброса порта.
- Grafana и Prometheus опубликованы на loopback ВМ. Для Grafana используйте туннель с клиентского компьютера:

```powershell
ssh -L 3000:127.0.0.1:3000 -p 22 allah@192.168.31.250
```

Затем откройте `http://localhost:3000`. Учётные данные зависят от `.env`.

## Что приложить к отчёту

1. Inventory и структуру Ansible-проекта.
2. Полный успешный вывод playbook с `failed=0`.
3. Проверки Docker, Nginx, UFW, Fail2ban.
4. `docker compose ps` и healthcheck.
5. Проверку приложения через Nginx; если есть 502 — сначала устранить или честно описать ограничение.

Не включайте в отчёт секреты, пароли и приватные ключи.
