# agent-vps-bootstrap

Bootstrap scripts for AI-agent users on Linux VPS: SSH key provisioning + least-privilege permissions.

Два независимых скрипта. Каждый ставится и запускается **на своей машине**:

| Скрипт | Где запускать | Что делает |
|---|---|---|
| **`ssh-key-provision`** | Локальный ПК (откуда выпускаются ключи) | Интерактивно выпускает SSH-ключи с суффиксом хоста и добавляет `Host`-алиас в `~/.ssh/config` |
| **`agent-permissions`** | VPS (от `root`) | Интерактивно настраивает пользователя-агента: группы, `sudoers.d`, SSH-ключи |

## Требования

- `bash`, `openssh` (`ssh-keygen`, `ssh-copy-id`, `ssh`), `sudo`
- `ssh-key-provision` — от `root` или от владельца ключа
- `agent-permissions` — только от `root` на VPS

---

## Установка `ssh-key-provision` (на локальном ПК)

```bash
git clone --depth 1 https://github.com/hargluk/agent-vps-bootstrap.git /tmp/agent-vps-bootstrap
sudo install -m 755 /tmp/agent-vps-bootstrap/ssh-key-provision.sh /usr/local/bin/ssh-key-provision
rm -rf /tmp/agent-vps-bootstrap
```

После установки:

```bash
sudo ssh-key-provision
```

---

## Установка `agent-permissions` (на VPS, от `root`)

```bash
git clone --depth 1 https://github.com/hargluk/agent-vps-bootstrap.git /tmp/agent-vps-bootstrap
sudo install -m 755 /tmp/agent-vps-bootstrap/agent-permissions.sh /usr/local/bin/agent-permissions
rm -rf /tmp/agent-vps-bootstrap
```

После установки:

```bash
sudo agent-permissions
```

---

## Сценарий для нового VPS

**Шаг 1 — на VPS (от `root`, через консоль провайдера):**

```bash
git clone --depth 1 https://github.com/hargluk/agent-vps-bootstrap.git /tmp/agent-vps-bootstrap
sudo install -m 755 /tmp/agent-vps-bootstrap/agent-permissions.sh /usr/local/bin/agent-permissions
rm -rf /tmp/agent-vps-bootstrap

sudo agent-permissions
```

Создайте пользователя-агента, при желании добавьте публичный ключ (пункт меню «Добавить SSH-ключ») или сделайте это позже через `ssh-copy-id`.

**Шаг 2 — на локальном ПК:**

```bash
git clone --depth 1 https://github.com/hargluk/agent-vps-bootstrap.git /tmp/agent-vps-bootstrap
sudo install -m 755 /tmp/agent-vps-bootstrap/ssh-key-provision.sh /usr/local/bin/ssh-key-provision
rm -rf /tmp/agent-vps-bootstrap

sudo ssh-key-provision
```

После этого подключение сводится к одному алиасу:

```bash
ssh <agent_user>-<vps_host>
```

---

## `ssh-key-provision` (локальный ПК)

Интерактивный выпуск SSH-ключей.

### Запуск

```bash
sudo ssh-key-provision
```

### Что спрашивает (по очереди)

1. Локальный пользователь — владелец ключа (по умолчанию `$SUDO_USER`)
2. Пользователь на удалённом сервере
3. Адрес/хост удалённого сервера
4. SSH-порт (по умолчанию `22`)
5. Типы ключей через запятую: `ed25519`, `rsa`, `ecdsa`
6. Комментарий ключа (по умолчанию `<remote_user>@<host>`)
7. Passphrase (y/N)
8. Публикация `.pub` через `ssh-copy-id` (y/N)
9. Alias для `~/.ssh/config` (по умолчанию `<remote_user>-<host>`)

### Что делает

- Создаёт `~/.ssh` с правами `700` и правильным владельцем
- Генерирует ключи с **обязательным суффиксом хоста**: `id_<type>_<remote_user>_<HOST>`
- Выставляет права: `600` на приватный, `644` на публичный
- **Всегда** пишет `Host <alias>` в `~/.ssh/config` (с `IdentitiesOnly yes` и `IdentityFile` на каждый выпущенный ключ)
- Опционально: копирует `.pub` на сервер через `ssh-copy-id`
- При совпадении имени спрашивает разрешение на перезапись

### Пример диалога

```
[1/9] Локальный пользователь (владелец ключа)
  Имя [localuser]:
[2/9] Пользователь на удалённом сервере
  Имя: agentuser
[3/9] Адрес удалённого сервера
  IP или hostname: 203.0.113.10
[4/9] SSH-порт
  Порт [22]:
[5/9] Типы ключей (через запятую: ed25519, rsa, ecdsa)
  Типы [ed25519]: ed25519,rsa
[6/9] Комментарий ключа
  Комментарий [agentuser@203.0.113.10]:
[7/9] Passphrase (шифрование ключа на диске)
  Задать passphrase? [y/N]:
[8/9] Публикация ключа на сервер
  Скопировать .pub через ssh-copy-id? [y/N]:
[9/9] Alias для ~/.ssh/config
  Host alias [agentuser-203.0.113.10]:
```

На выходе:

```
Готово
  Ключ:  /home/localuser/.ssh/id_ed25519_agentuser_203.0.113.10
  Pub:   /home/localuser/.ssh/id_ed25519_agentuser_203.0.113.10.pub
  Ключ:  /home/localuser/.ssh/id_rsa_agentuser_203.0.113.10
  Pub:   /home/localuser/.ssh/id_rsa_agentuser_203.0.113.10.pub

Подключение:
  ssh agentuser-203.0.113.10
```

---

## `agent-permissions` (VPS, от `root`)

Интерактивное меню для настройки пользователя-агента. Ничего не делает автоматически — все действия выполняются по выбору из меню.

### Запуск

```bash
sudo agent-permissions
```

### Пункты меню

1. **Создать/настроить пользователя и группы** — создаёт пользователя (если его нет) через `adduser --disabled-password`, добавляет в группы `adm`, `systemd-journal`, `users` (если они существуют в системе).
2. **Добавить SSH-ключ** — добавляет публичный ключ в `~/.ssh/authorized_keys` указанного пользователя.
3. **Настроить `sudoers.d`** — создаёт файл `/etc/sudoers.d/<user>-logs` с ограниченными правилами `NOPASSWD` (по выбору: `journalctl`, `systemctl status`, `systemctl is-active`).
4. **Проверить права `.ssh`** — приводит в порядок права на `~/.ssh` (`700`), `authorized_keys` (`600`) и домашний каталог (`go-w`).

### Безопасность

- Перед установкой `sudoers-файла` его содержимое проверяется через `visudo -cf`. При ошибке синтаксиса файл не устанавливается.
- При перезаписи существующего `sudoers-файла` создаётся резервная копия с меткой времени (`<file>.bak.YYYYMMDD-HHMMSS`).
- Скрипт **не даёт** агенту `NOPASSWD: ALL` — только узкие правила для чтения логов.

### Пример сессии

```
Меню:
  1) Создать/настроить пользователя и группы
  2) Добавить SSH-ключ
  3) Настроить sudoers.d
  4) Проверить права .ssh
  0) Выход

Выбор: 1

Имя пользователя [agentuser]:
Пользователь agentuser уже существует: agentuser adm systemd-journal users
 уже в группе adm
 уже в группе systemd-journal
 уже в группе users

ВАЖНО: чтобы новые группы применились к текущей сессии,
нужен перелогин пользователя agentuser (выйти/зайти по SSH).
sudoers-правила работают сразу, но чтение journald — только после перелогина.
```

> **Важно:** после добавления пользователя в группы `adm` / `systemd-journal` может потребоваться перелогин (выйти и зайти по SSH), чтобы новые группы применились к сессии. `sudoers`-правила начинают действовать сразу.

---

## Если `--deploy` не сработал (нет парольного доступа к VPS)

На локальном ПК посмотрите публичный ключ:

```bash
cat /home/localuser/.ssh/id_ed25519_agentuser_203.0.113.10.pub
```

На VPS от `root` добавьте его в `authorized_keys` агента:

```bash
sudo mkdir -p /home/agentuser/.ssh
echo 'ssh-ed25519 AAAA... agentuser@203.0.113.10' | sudo tee -a /home/agentuser/.ssh/authorized_keys
sudo chown -R agentuser:agentuser /home/agentuser/.ssh
sudo chmod 700  /home/agentuser/.ssh
sudo chmod 600  /home/agentuser/.ssh/authorized_keys
sudo chmod go-w /home/agentuser
```

Либо воспользуйтесь пунктом «Добавить SSH-ключ» в меню `agent-permissions`.

---

## Troubleshooting

### `Permission denied (publickey)`

На VPS от `root`:

```bash
chmod 700  /home/agentuser/.ssh
chmod 600  /home/agentuser/.ssh/authorized_keys
chmod go-w /home/agentuser
sudo sshd -T | grep -E "pubkeyauthentication|authorizedkeysfile|allowusers|denyusers"
```

На локальном ПК:

```bash
ssh -vvv agentuser-203.0.113.10
```

### `Host key verification failed` (пересоздали VPS)

```bash
ssh-keygen -R 203.0.113.10
```

### `command not found`

Проверьте, что установили именно тот скрипт, который нужен на этой машине:

```bash
ls -l /usr/local/bin/ssh-key-provision   # должен быть на локальном ПК
ls -l /usr/local/bin/agent-permissions   # должен быть на VPS
echo "$PATH" | tr ':' '\n' | grep /usr/local/bin
```

### `agent-permissions` не запускается

Убедитесь, что запускаете от `root`:

```bash
sudo agent-permissions
```

Скрипт проверяет `EUID -ne 0` и завершится с ошибкой, если запущен не от root.

---

## Заметки

- Ключи всегда с суффиксом `_<HOST>` — один и тот же пользователь-агент на разных VPS не перепутается.
- В `~/.ssh/config` у каждой записи стоит `IdentitiesOnly yes` — ssh-agent не будет подсовывать лишние ключи.
- `agent-permissions` не даёт агенту `NOPASSWD: ALL` — только узкие правила для `journalctl` (и, опционально, `systemctl status`).
- Все изменения `sudoers` проверяются через `visudo -cf` перед применением.

## Лицензия

MIT
