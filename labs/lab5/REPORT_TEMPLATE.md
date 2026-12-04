# Отчёт по ЛР5: настройка виртуальной машины с Ansible

> Шаблон. Перед сдачей замените поля в квадратных скобках фактическими данными и вставьте собственные скриншоты. Удалите пункты, которые не выполнялись. Не включайте секреты из `.env`.

## Задание

Разработать конфигурацию Ansible для автоматизации настройки виртуальной машины, включая установку системных пакетов, настройку окружения и подготовку/запуск необходимых сервисов.

## Исходная среда

- ОС: Ubuntu 26.04.1 LTS, x86_64;
- гипервизор: VirtualBox;
- пользователь: `allah`;
- SSH: порт 22;
- Ansible: Core 2.20.1;
- способ запуска: Ansible запускается локально на ВМ через `inventory/vm-local.yml`.

## 1. Структура проекта

Опишите используемые файлы: `ansible.cfg`, `inventory/vm-local.yml`, `group_vars/all.yml`, `playbooks/setup.yml` и роли `common`, `security`, `docker`, `nginx`, `app`.

**[Вставить скриншот дерева проекта и/или inventory.]**

## 2. Реализованные роли

### 2.1. common

Опишите фактически настроенные locale/timezone, системные пакеты, пользователя приложения, каталог и sysctl.

### 2.2. security

Опишите фактические параметры SSH, UFW и Fail2ban. Для проверенной ВМ SSH остаётся на 22/tcp, парольная аутентификация включена. В UFW разрешены 22, 80, 443 и 82/tcp.

### 2.3. docker

Опишите проверку/установку Docker Engine и Compose, состояние службы, логирование и добавление пользователя в группу `docker`. Укажите фактически проверенные версии.

### 2.4. nginx

Опишите установку Nginx, шаблоны, проверку `nginx -t` и конфигурацию reverse proxy. Укажите результат фактической проверки URL через порт 82. Не заявляйте успешный proxy, если получен `502`.

### 2.5. app

Опишите использование существующего Git checkout, настройку прав и подготовку каталога. Уточните, что Ansible не делает `git pull` и не создаёт `.env`; рабочий `.env` подготовлен отдельно.

## 3. Проверка конфигурации и применение

Приведите команды, которые действительно запускались:

```bash
ansible-inventory -i inventory/vm-local.yml --host vm
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --syntax-check
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml --check --diff
ansible-playbook -i inventory/vm-local.yml playbooks/setup.yml
```

**[Вставить скриншот полного успешного запуска и PLAY RECAP с failed=0.]**

## 4. Проверка после настройки

Укажите фактические результаты следующих проверок:

```bash
systemctl is-active docker nginx fail2ban
docker --version
docker compose version
sudo ufw status verbose
id
```

**[Вставить скриншот состояний служб, версий Docker/Compose и UFW.]**

## 5. Запуск приложения и healthcheck

Приложение запускается отдельно от Ansible:

```bash
cd /opt/ITMO-ACS-Backend-2026-A/labs/lab3
docker compose config
docker compose up -d
docker compose ps
./scripts/healthcheck.sh
curl -i http://localhost:82
```

Опишите результаты. Различайте успешный healthcheck сервисов и доступность gateway через Nginx: это отдельные проверки.

**[Вставить скриншоты docker compose ps и healthcheck.]**

**[Вставить отдельный скриншот проверки через Nginx; если запрос возвращает 502 — описать это как ограничение, не как успешный результат.]**

## Заключение

Кратко перечислите, что Ansible фактически настроил и какие проверки успешно прошли. Отдельно укажите незавершённые проверки. Не называйте работу полностью проверенной, если reverse proxy или приложение остаются неисправны.
