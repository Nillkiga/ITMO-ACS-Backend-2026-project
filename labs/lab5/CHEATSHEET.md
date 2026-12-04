# Шпаргалка — ЛР5 Ansible на локальной ВМ

Запускайте команды из `/opt/ITMO-ACS-Backend-2026-A/labs/lab5`. Для учебной ВМ используйте `inventory/vm-local.yml`. `inventory/hosts.yml` и стандартные Makefile targets обращаются к другому серверу.

## Основной порядок

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab5
ansible-inventory -i inventory/vm-local.yml --host vm
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --syntax-check
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --list-tasks
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --check --diff
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml
```

Check-mode не всегда симулирует установку пакетов и запуск служб. Успешный check-mode не заменяет реальный запуск.

## Диагностика Ansible

```bash
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml -v
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml -vv
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --syntax-check
```

Не используйте `--start-at-task` как обычный способ запуска: он может перескочить подготовительные роли и дать вводящий в заблуждение результат.

## Состояние ВМ

```bash
systemctl is-active docker nginx fail2ban
docker --version
docker compose version
sudo ufw status verbose
id
getent group docker
```

Если `allah` только что добавили в группу `docker`, откройте новую SSH-сессию.

## Приложение

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose config
docker compose up -d
docker compose ps
docker compose logs --tail=100 restaurant-service
./scripts/healthcheck.sh
curl -i http://localhost:82
```

`.env` создаётся вручную. Не печатайте его и не включайте в Git. Для проверки прав:

```bash
stat -c '%U:%G %a %n' .env
```

Ожидается владелец `allah:allah` и mode `600`.

## Проверка Nginx 502

```bash
sudo nginx -t
sudo journalctl -u nginx -n 50 --no-pager
docker compose ps gateway
docker compose logs --tail=100 gateway
curl -i http://127.0.0.1:8010/health
```

502 от Nginx и успешный healthcheck контейнеров — разные результаты. Не считайте reverse proxy подтверждённым, пока запрос через порт 82 не проходит ожидаемо.

## Monitoring endpoints

Prometheus/Grafana опубликованы на loopback ВМ. Для Grafana создайте туннель на клиентской машине:

```powershell
ssh -L 3000:127.0.0.1:3000 -p 22 allah@192.168.31.250
```

Затем откройте `http://localhost:3000`. Prometheus можно туннелировать аналогично на порт 9090. Само наличие контейнеров не доказывает, что targets, dashboard и Loki queries корректно работают.
