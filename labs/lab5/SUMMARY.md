# Итоги ЛР5 — Ansible

## Назначение

Лабораторная работа автоматизирует настройку Ubuntu ВМ с помощью Ansible: системные пакеты, параметры ОС, Docker/Compose, Nginx, UFW, Fail2ban и подготовку каталога приложения.

## Фактическая среда проверки

- Ubuntu 26.04.1 LTS, x86_64, VirtualBox;
- пользователь `allah`, SSH-порт 22;
- Ansible Core 2.20.1;
- Docker Engine 29.1.3 и Docker Compose 2.40.3.

Ansible запускается на самой ВМ с `inventory/vm-local.yml` и `ansible_connection: local`. `inventory/hosts.yml` оставлен для отдельного сервера и не применяется к этой ВМ. В `setup.yml` явно подключён `group_vars/all.yml`.

## Роли

- `common` — обновление ОС, базовые пакеты, locale/timezone, пользователь приложения, каталог проекта и sysctl.
- `security` — SSH-настройки, UFW и Fail2ban. Для учебной ВМ сохранены SSH 22 и вход по паролю; UFW разрешает порты 22, 80, 443 и 82.
- `docker` — проверка/установка Docker, запуск службы, конфигурация логирования, добавление пользователя в группу `docker` и проверка Compose.
- `nginx` — установка и запуск Nginx, шаблоны конфигурации, проверка `nginx -t`, logrotate. Целевая схема: порт 82 → gateway на 8010.
- `app` — подготовка существующего checkout, права скриптов и каталога. Существующий Git checkout используется без `git pull`; клонирование предусмотрено только в пустой каталог. `.env` Ansible не создаёт и не перезаписывает.

## Результат запуска

Полный запуск `setup.yml` на ВМ завершился с `failed=0`. Docker, Nginx, Fail2ban и UFW активны; Docker Compose работает. Приложение и monitoring стек запускались отдельно через Compose. Контейнеры отображались запущенными, а `healthcheck.sh` сообщил, что пять сервисов healthy.

Это подтверждает выполнение настройки ОС, но не все проверки приложения: `curl http://localhost:82` вернул `502 Bad Gateway`. Следовательно, Nginx reverse proxy до gateway требует отдельной проверки и не считается завершённым.

## `.env`

Рабочий файл создаётся вручную в `labs/lab3/.env`, не включается в Git и не передаётся в Ansible. На проверенной ВМ подтверждены владелец `allah:allah` и права `0600`. Содержимое `.env` в отчёт не включать.

## Проверочные команды

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab5
ansible-inventory -i inventory/vm-local.yml --host vm
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --syntax-check
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --check --diff
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml
```

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose config
docker compose up -d
docker compose ps
./scripts/healthcheck.sh
curl -i http://localhost:82
```

`make ping` использует default inventory `inventory/hosts.yml` и проверяет удалённый сервер, не локальную ВМ. Для локального управления указывайте `-i inventory/vm-local.yml`.

## Состав проекта

Основные части `labs/lab5`:

```text
ansible.cfg
inventory/{hosts.yml,vm-local.yml}
group_vars/all.yml
playbooks/{setup,quick-setup,deploy,update,healthcheck}.yml
roles/{common,docker,nginx,security,app}/
README.md, QUICKSTART.md, START_HERE.md
CHEATSHEET.md, FAQ.md, COMPLETED.md, SUMMARY.md
REPORT_TEMPLATE.md
```

Утверждения о выполнении дополнительных playbooks относятся только к тем из них, которые реально запускались и проверялись.
