# Архив: переписанные версии файлов

Здесь лежат версии, которые пришлось переписать при переходе от
Compose-деплоя (ДЗ6) к деплою в Kubernetes (ДЗ8).

Активная версия — `.github/workflows/deploy.yml`. Этот файл **не
запускается**: GitHub Actions читает только `.github/workflows/`.

| Файл | Откуда | Задание |
|---|---|---|
| `hw6-compose/deploy.compose.yml` | старый `.github/workflows/deploy.yml` (Compose-деплой) | ДЗ6 |

## Что НЕ заархивировано и почему

| Файл | Почему остался в основном дереве |
|---|---|
| `project/docker-compose.yaml` | рабочий локальный запуск приложения (и стек мониторинга ЛР6 — без изменений) |
| `project/roles/`, `playbooks/`, `inventory/` | Ansible (ЛР5) — по-прежнему рабочий |
| `project/monitoring/` | конфиги используются и в Compose, и в `k8s/05-monitoring.yaml` |
| `project/k8s/00–07-*.yaml` | ЛР7 — базовые манифесты для `k8s/03-app` |

## Как вернуть Compose-деплой

```bash
cp archive/hw6-compose/deploy.compose.yml .github/workflows/deploy.yml
```
