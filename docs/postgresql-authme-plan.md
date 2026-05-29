# План: PostgreSQL для AuthMe (Ubuntu 24.04)

> **Важно:** используется **PostgreSQL**, не MySQL/MariaDB.

## 1. Полное удаление PostgreSQL

```bash
sudo systemctl stop postgresql
sudo apt-get purge -y 'postgresql*'
sudo rm -rf /var/lib/postgresql /var/log/postgresql /etc/postgresql
sudo apt-get autoremove -y
```

## 2. Чистая установка

```bash
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql postgresql-contrib
```

## 3. Сеть и безопасность

| Параметр | Значение |
|----------|----------|
| Порт | **9820** (вместо 5432) |
| `listen_addresses` | `'*'` (фильтр только через `pg_hba.conf`) |
| Разрешённые IP | `94.26.249.202`, `185.137.233.164`, `212.41.30.76` |
| Локально | `127.0.0.1` только для роли `authme_user` |

Файлы: `/etc/postgresql/16/main/postgresql.conf`, `pg_hba.conf`

## 4. База данных

| Параметр | Значение |
|----------|----------|
| Имя БД | `authme_db` |
| Таблица | `authme` (совместимая схема с AuthMe) |
| Владелец БД | `authme_user` |

## 5. Три учётные записи (роли PostgreSQL)

Соответствие вашим блокам MySQL-конфига:

| # | Было (MySQL) | PostgreSQL роль | Назначение | С localhost |
|---|--------------|-----------------|------------|-------------|
| 1 | `authme_user` @ 127.0.0.1 | `authme_user` | Основной сервер / плагин на той же машине | Да |
| 2 | `receiving` @ 185.137.233.164 | `receiving` | Приём данных с удалённого хоста | Только с 3 IP |
| 3 | `authme_user` @ 185.137.233.164 (другой пароль) | `authme_user2` | Второй инстанс (в PG нельзя два логина с одним именем) | Только с 3 IP |

Пароль основной БД/роли `authme_user`: задаётся переменной `AUTHME_USER_PASSWORD` при установке.

## 6. Проверка

```bash
# Слушает порт 9820
sudo lsof -iTCP:9820 -sTCP:LISTEN

# Локальный вход (должен работать)
PGPASSWORD='...' psql -h 127.0.0.1 -p 9820 -U authme_user -d authme_db -c "SELECT current_user;"

# receiving с localhost (должен отказать — нет записи в pg_hba)
PGPASSWORD='...' psql -h 127.0.0.1 -p 9820 -U receiving -d authme_db
```

С удалённых IP (`94.26.249.202`, `185.137.233.164`, `212.41.30.76`) проверьте все три роли.

## 7. AuthMe / JDBC

Стандартный AuthMe рассчитан на **MySQL**. Для PostgreSQL нужен JDBC-драйвер PostgreSQL и URL вида:

```text
jdbc:postgresql://HOST:9820/authme_db
```

Уточните в документации вашей сборки AuthMe поддержку PostgreSQL; при необходимости используйте конвертер или форк с поддержкой PG.

## 8. Автоматизация

```bash
export AUTHME_USER_PASSWORD='...'
export RECEIVING_PASSWORD='...'
export AUTHME_USER2_PASSWORD='...'
sudo -E bash scripts/postgresql-authme-setup.sh
```

## 9. Firewall (на продакшене)

```bash
sudo ufw allow from 94.26.249.202 to any port 9820 proto tcp
sudo ufw allow from 185.137.233.164 to any port 9820 proto tcp
sudo ufw allow from 212.41.30.76 to any port 9820 proto tcp
```
