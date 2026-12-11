# Архив наработок прошлых работ

Здесь лежат конфиги прошлых заданий, которые **больше не участвуют** в
текущем деплое (ДЗ8 — Kubernetes). Они нужны для отчётов, повторения и
восстановления истории.

## Что внутри

| Папка | Откуда | Задание |
|---|---|---|
| `hw6-compose/` | старый `.github/workflows/deploy.yml` (Compose-деплой) | ДЗ6 |
| `lr6-monitoring/` | фрагмент `project/docker-compose.yaml` с Prometheus/Grafana/Loki/cAdvisor | ЛР6 |

## Что осталось в основном дереве и почему

| Файл / папка | Почему не в архиве |
|---|---|
| `project/roles/`, `project/playbooks/`, `project/inventory/`, `project/group_vars/` | Ansible (ЛР5) — по-прежнему рабочий способ настройки сервера |
| `project/monitoring/` | конфиги Prometheus/Loki/Grafana используются в `k8s/05-monitoring.yaml` |
| `project/k8s/00–07-*.yaml` | ЛР7 — базовые манифесты, от них собирается `k8s/03-app` |
| `project/docker-compose.yaml` | локальный запуск приложения (и БД для разработки) |
| `project/scripts/healthcheck.sh`, `init-env.sh` | нужны Compose-режиму и Ansible |
| `reports/*.md`, `reports/*.docx` | документация и отчёты |

## Что поменялось в основном дереве при архивации

- `project/docker-compose.yaml` — **удалены сервисы мониторинга**
  (`prometheus`, `blackbox-exporter`, `grafana`, `loki`, `promtail`,
  `node-exporter`, `cadvisor`). В Kubernetes они разворачиваются из
  `k8s/05-monitoring.yaml`. Полный Compose-стек — в
  `archive/lr6-monitoring/docker-compose.monitoring.yml`.
  Тома `prometheus_data`, `grafana_data`, `loki_data` в `volumes:` оставлены,
  чтобы ничего не удалять с сервера (они просто не используются).

  Если нужен Compose-мониторинг обратно — вставить содержимое
  `docker-compose.monitoring.yml` внутрь `services:` перед `networks:`.

- `.github/workflows/deploy.yml` — единственный активный workflow (ДЗ8,
  Kubernetes). Старый Compose-вариант лежит в
  `archive/hw6-compose/deploy.compose.yml` и **не запускается**, потому что
  GitHub Actions читает только `.github/workflows/`.

## Как восстановить

```bash
# Compose-деплой вместо Kubernetes
cp archive/hw6-compose/deploy.compose.yml .github/workflows/deploy.yml

# Compose-мониторинг обратно в docker-compose.yaml
# (вставить содержимое docker-compose.monitoring.yml перед `networks:`)
```
