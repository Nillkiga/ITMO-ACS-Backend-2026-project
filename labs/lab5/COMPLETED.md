# ЛР5 — состояние выполнения

## Подтверждено на учебной ВМ

Среда: Ubuntu 26.04.1 LTS, x86_64, VirtualBox; пользователь `allah`; Ansible Core 2.20.1; Docker Engine 29.1.3; Docker Compose 2.40.3.

Ansible запускался локально на ВМ через `inventory/vm-local.yml`. Полный `setup.yml` завершился с `failed=0`. По результатам запуска:

- настроены базовые параметры ОС и установлены системные пакеты;
- включены Docker, Nginx, UFW и Fail2ban;
- сохранён SSH-порт 22 и парольная аутентификация для текущей учебной ВМ;
- применены правила UFW для 22/tcp, 80/tcp, 443/tcp и 82/tcp;
- существующий Git checkout `/opt/ITMO-ACS-Backend-2026-A` использован без `git pull`;
- `.env` не создаётся Ansible и хранится отдельно с правами `allah:allah`, `0600`.

Приложение и monitoring-компоненты были запущены отдельно командой `docker compose up -d`. Контейнеры отображались в `docker compose ps`, а `scripts/healthcheck.sh` сообщил об успешной проверке пяти сервисов.

## Ограничения проверки

- `curl http://localhost:82` вернул `502 Bad Gateway`. Поэтому Nginx reverse proxy до приложения нельзя считать успешно подтверждённым.
- `make ping` использует `inventory/hosts.yml`, который адресует удалённый сервер `192.168.31.41`; он не предназначен для локальной ВМ. Для ВМ используйте `inventory/vm-local.yml`.
- Успешный Ansible recap подтверждает применение настройки ОС, но не заменяет проверку приложения и monitoring.

## Команды воспроизведения и проверки

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab5
ansible-inventory -i inventory/vm-local.yml --host vm
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --syntax-check
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --check --diff
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml
systemctl is-active docker nginx fail2ban
sudo ufw status verbose
```

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose config
docker compose up -d
docker compose ps
./scripts/healthcheck.sh
curl -i http://localhost:82
```

Перед сдачей приложите фактические скриншоты успешного запуска и проверок. Не скрывайте известное ограничение с ответом 502 и не включайте секреты из `.env`.
