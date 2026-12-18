#!/usr/bin/env bash
# agent-permissions.sh — интерактивная настройка read-only доступа для ИИ-агента на внешнем VPS.
# Запуск: sudo ./agent-permissions.sh
# Ничего не делает автоматически, все действия — по выбору из меню.

set -o pipefail

USERNAME="${USERNAME:-aiagent}"

# ---------- helpers ----------
need_root() {
    if [[ $EUID -ne 0 ]]; then
        echo "ERROR: запускать под root (sudo $0)" >&2
        exit 1
    fi
}

pause() { read -rp "Нажмите Enter для продолжения..." _; }

ask() {
    local prompt="$1" default="${2:-}" var
    read -rp "${prompt}${default:+ [${default}]}: " var
    echo "${var:-$default}"
}

confirm() {
    local prompt="$1"
    read -rp "$prompt (y/n): " yn
    [[ "$yn" == "y" || "$yn" == "Y" ]]
}

ask_user() {
    local u
    u=$(ask "Имя пользователя" "$USERNAME")
    USERNAME="$u"
    if [[ -z "$u" ]]; then
        echo "Пустое имя — отмена."
        return 1
    fi
    if ! id "$u" >/dev/null 2>&1; then
        echo "Пользователь '$u' не существует."
        return 1
    fi
    return 0
}

# Валидирует контент через visudo -cf и ставит файл с правами 440.
write_sudoers() {
    local fname="$1" content="$2"
    local target="/etc/sudoers.d/${fname}"
    local tmp; tmp=$(mktemp)
    printf '%s\n' "$content" > "$tmp"

    if ! visudo -cf "$tmp" >/dev/null 2>&1; then
        echo "ОШИБКА СИНТАКСИСА sudoers:"
        visudo -cf "$tmp" || true
        rm -f "$tmp"
        return 1
    fi

    if [[ -f "$target" ]] && ! cmp -s "$tmp" "$target"; then
        local bak="${target}.bak.$(date +%Y%m%d-%H%M%S)"
        cp -a "$target" "$bak"
        echo "Бэкап: $bak"
    fi

    install -m 440 -o root -g root "$tmp" "$target"
    echo "Установлено: $target"
    rm -f "$tmp"
}

# ---------- actions ----------

# 1. Создать/настроить пользователя и группы
do_user() {
    local u
    u=$(ask "Имя пользователя" "$USERNAME")
    [[ -z "$u" ]] && { echo "Отмена."; return 1; }
    USERNAME="$u"

    if id "$u" >/dev/null 2>&1; then
        echo "Пользователь $u уже существует: $(id -nG "$u")"
    else
        adduser --disabled-password --gecos "" "$u"
        echo "Создан: $u"
    fi

    for g in adm systemd-journal users; do
        if ! getent group "$g" >/dev/null 2>&1; then
            echo "  группа $g отсутствует — пропуск"
            continue
        fi
        if id -nG "$u" | tr ' ' '\n' | grep -qx "$g"; then
            echo "  уже в группе $g"
        else
            usermod -aG "$g" "$u"
            echo "  добавлен в группу $g"
        fi
    done

    echo
    echo "ВАЖНО: чтобы новые группы применились к текущей сессии,"
    echo "нужен перелогин пользователя $u (выйти/зайти по SSH)."
    echo "sudoers-правила работают сразу, но чтение journald — только после перелогина."
}

# 2. Добавить SSH-ключ
do_ssh() {
    local u key home
    u=$(ask "Имя пользователя" "$USERNAME")
    [[ -z "$u" ]] && { echo "Отмена."; return 1; }
    USERNAME="$u"
    if ! id "$u" >/dev/null 2>&1; then
        echo "Пользователь '$u' не существует — сначала создайте его (пункт 1)."
        return 1
    fi

    echo "Вставьте публичный ключ (одной строкой) или укажите путь к файлу:"
    read -rp "> " key
    key="${key//$'\r'/}"
    if [[ -z "$key" ]]; then
        echo "Пусто — отмена."
        return 1
    fi
    if [[ -f "$key" ]]; then
        key=$(head -n1 "$key" | tr -d '\r')
    fi
    if ! echo "$key" | grep -qE '^(ssh-|ecdsa-|sk-)'; then
        echo "Не похоже на публичный ключ."
        confirm "Продолжить всё равно?" || return 1
    fi

    home="/home/$u"
    install -d -m 700 -o "$u" -g "$u" "$home/.ssh"
    install -m 600 -o "$u" -g "$u" /dev/null "$home/.ssh/authorized_keys"
    if grep -qF "$key" "$home/.ssh/authorized_keys"; then
        echo "Ключ уже присутствует — не добавляю."
    else
        printf '%s\n' "$key" >> "$home/.ssh/authorized_keys"
        echo "Ключ добавлен."
    fi
    chown -R "$u:$u" "$home/.ssh"
    chmod 750 "$home"
    chmod 700 "$home/.ssh"
    chmod 600 "$home/.ssh/authorized_keys"
    echo "Готово: $home/.ssh/authorized_keys"
}

# 3. sudoers: journalctl / ausearch / systemctl status
do_sudoers_logs() {
    ask_user || return 1
    local j a s parts=() content
    j=$(command -v journalctl  || true)
    a=$(command -v ausearch    || true)
    s=$(command -v systemctl   || true)
    [[ -n "$j" ]] && parts+=("$j")
    [[ -n "$a" ]] && parts+=("$a")
    [[ -n "$s" ]] && parts+=("$s status *, $s is-active *")
    if [[ ${#parts[@]} -eq 0 ]]; then
        echo "Не найдены journalctl / ausearch / systemctl — пропуск."
        return 1
    fi
    local joined=""
    for p in "${parts[@]}"; do
        [[ -n "$joined" ]] && joined+=", "
        joined+="$p"
    done
    content="$USERNAME ALL=(root) NOPASSWD: $joined"
    write_sudoers "${USERNAME}-logs" "$content"
}

# 4. sudoers: nginx -t
do_sudoers_nginx() {
    ask_user || return 1
    local n; n=$(command -v nginx || true)
    [[ -z "$n" ]] && { echo "nginx не найден."; return 1; }
    write_sudoers "${USERNAME}-nginx" "$USERNAME ALL=(root) NOPASSWD: $n -t"
}

# 5. sudoers: fail2ban-client status
do_sudoers_fail2ban() {
    ask_user || return 1
    local f; f=$(command -v fail2ban-client || true)
    [[ -z "$f" ]] && { echo "fail2ban-client не найден."; return 1; }
    write_sudoers "${USERNAME}-fail2ban" \
"$USERNAME ALL=(root) NOPASSWD: $f status
$USERNAME ALL=(root) NOPASSWD: $f status *"
}

# 6. sudoers: ufw status
do_sudoers_ufw() {
    ask_user || return 1
    local w; w=$(command -v ufw || true)
    [[ -z "$w" ]] && { echo "ufw не найден."; return 1; }
    write_sudoers "${USERNAME}-ufw" \
"$USERNAME ALL=(root) NOPASSWD: $w status, $w status verbose, $w status numbered"
}

# 7. sudoers: docker logs *
do_sudoers_docker_logs() {
    ask_user || return 1
    local d; d=$(command -v docker || true)
    [[ -z "$d" ]] && { echo "docker не найден."; return 1; }
    write_sudoers "${USERNAME}-docker-logs" "$USERNAME ALL=(root) NOPASSWD: $d logs *"
}

# 8. sudoers: docker inspect <container>
do_sudoers_docker_inspect() {
    ask_user || return 1
    local d c; d=$(command -v docker || true)
    [[ -z "$d" ]] && { echo "docker не найден."; return 1; }
    c=$(ask "Имя контейнера (без пробелов)")
    [[ -z "$c" ]] && { echo "Отмена."; return 1; }
    write_sudoers "${USERNAME}-docker-inspect-${c}" \
"$USERNAME ALL=(root) NOPASSWD: $d inspect $c"
}

# 9. Docker → journald
do_docker_journald() {
    local dj="/etc/docker/daemon.json"
    echo "Файл: $dj"
    if [[ -f "$dj" ]] && grep -q '"log-driver"[[:space:]]*:[[:space:]]*"journald"' "$dj"; then
        echo "Уже настроено: log-driver=journald"
        return 0
    fi
    echo "Текущее содержимое:"
    if [[ -f "$dj" ]]; then
        cat "$dj"
    else
        echo "(файла нет)"
    fi
    echo
    confirm "Добавить/выставить \"log-driver\": \"journald\"?" || return 1

    if [[ -f "$dj" ]]; then
        cp -a "$dj" "${dj}.bak.$(date +%Y%m%d-%H%M%S)"
        if command -v python3 >/dev/null 2>&1; then
            python3 - "$dj" <<'PY'
import json, sys
p = sys.argv[1]
with open(p) as f:
    d = json.load(f)
d["log-driver"] = "journald"
with open(p, "w") as f:
    json.dump(d, f, indent=2, ensure_ascii=False)
PY
        elif command -v jq >/dev/null 2>&1; then
            jq '.["log-driver"]="journald"' "$dj" > "${dj}.tmp" && mv "${dj}.tmp" "$dj"
        else
            echo "Нужен python3 или jq для правки JSON."
            return 1
        fi
    else
        install -d -m 755 /etc/docker
        cat > "$dj" <<'JSON'
{
  "log-driver": "journald"
}
JSON
    fi

    python3 -m json.tool "$dj" >/dev/null 2>&1 || { echo "JSON невалиден!"; return 1; }
    echo "daemon.json обновлён."
    echo
    echo "Дальше вручную (в окно обслуживания):"
    echo "  systemctl restart docker"
    echo "  cd <compose-dir> && docker compose up -d --force-recreate <service>"
}

# 10. journald limits
do_journald_limits() {
    local jc="/etc/systemd/journald.conf"
    [[ ! -f "$jc" ]] && { echo "$jc не найден."; return 1; }
    local smu mrs
    smu=$(ask "SystemMaxUse" "500M")
    mrs=$(ask "MaxRetentionSec" "30d")
    echo "Текущие значения:"
    grep -E '^(SystemMaxUse|MaxRetentionSec)' "$jc" || echo "  (не заданы)"
    confirm "Заменить на SystemMaxUse=$smu, MaxRetentionSec=$mrs?" || return 1

    cp -a "$jc" "${jc}.bak.$(date +%Y%m%d-%H%M%S)"
    local tmp; tmp=$(mktemp)
    sed -E '/^[[:space:]]*SystemMaxUse[[:space:]]*=/d; /^[[:space:]]*MaxRetentionSec[[:space:]]*=/d' "$jc" > "$tmp"
    awk -v smu="$smu" -v mrs="$mrs" '
        BEGIN { done=0 }
        /^\[Journal\]/ { print; print "SystemMaxUse=" smu; print "MaxRetentionSec=" mrs; done=1; next }
        { print }
        END { if (!done) { print ""; print "[Journal]"; print "SystemMaxUse=" smu; print "MaxRetentionSec=" mrs } }
    ' "$tmp" > "${tmp}.new"
    mv "${tmp}.new" "$jc"
    rm -f "$tmp"

    systemctl restart systemd-journald
    echo "Применено."
    systemd-analyze cat-config systemd/journald.conf | grep -iE 'SystemMaxUse|MaxRetentionSec' || true
    journalctl --disk-usage || true
}

# 11. Защита .env
do_secure_env() {
    local paths p f count=0
    paths=$(ask "Пути (через пробел)" "/var/www")
    echo "ВНИМАНИЕ: это сделает .env доступным только root. Приложения,"
    echo "читающие .env под www-data и т.п., могут сломаться."
    confirm "Продолжить?" || return 1
    for p in $paths; do
        [[ -d "$p" ]] || { echo "  нет каталога: $p"; continue; }
        while IFS= read -r -d '' f; do
            chown root:root "$f"
            chmod 600 "$f"
            echo "  $f"
            count=$((count+1))
        done < <(find "$p" -maxdepth 5 -name '.env' -type f -print0 2>/dev/null)
    done
    echo "Обработано файлов: $count"
}

# 12. Quick install — только sudoers-правила
do_quick_all() {
    ask_user || return 1
    echo "Установлю sudoers для: logs, nginx (если есть), fail2ban (если есть), ufw (если есть), docker logs (если есть), crontab, authorized-keys."
    confirm "Продолжить?" || return 1
    do_sudoers_logs            || true
    do_sudoers_nginx           || true
    do_sudoers_fail2ban        || true
    do_sudoers_ufw             || true
    do_sudoers_docker_logs     || true
    do_sudoers_crontab         || true
    do_authorized_keys         || true
}

# 13. Показать текущее состояние
do_show() {
    local u; u=$(ask "Имя пользователя" "$USERNAME")
    USERNAME="$u"
    echo "=== id $u ==="
    id "$u" 2>&1 || true
    echo
    echo "=== sudo -l -U $u ==="
    sudo -l -U "$u" 2>&1 || true
    echo
    echo "=== /etc/sudoers.d/*${u}* ==="
    ls -l /etc/sudoers.d/*"$u"* 2>/dev/null || echo "  (нет файлов)"
    echo
    echo "=== authorized_keys ==="
    if [[ -f "/home/$u/.ssh/authorized_keys" ]]; then
        ls -l "/home/$u/.ssh/authorized_keys"
        echo "  ключей: $(wc -l < "/home/$u/.ssh/authorized_keys")"
        echo "  строки (первые 80 символов):"
        awk '{print "    " substr($0,1,80) "..."}' "/home/$u/.ssh/authorized_keys"
    else
        echo "  (файла нет)"
    fi
    echo
    echo "=== /etc/docker/daemon.json ==="
    if [[ -f /etc/docker/daemon.json ]]; then
        cat /etc/docker/daemon.json
    else
        echo "  (файла нет)"
    fi
    echo
    echo "=== journald limits ==="
    grep -E '^(SystemMaxUse|MaxRetentionSec)' /etc/systemd/journald.conf || echo "  (не заданы)"
    echo
    echo "=== journald disk usage ==="
    journalctl --disk-usage || true
    echo
    echo "=== authorized-keys-show (если установлен) ==="
    if [[ -x /usr/local/bin/authorized-keys-show ]]; then
        /usr/local/bin/authorized-keys-show 2>&1 | head -n 40 || true
    else
        echo "  (не установлен)"
    fi
}

# 14. sudoers: crontab -l -u * (чтение crontab всех пользователей)
do_sudoers_crontab() {
    ask_user || return 1
    local c; c=$(command -v crontab || true)
    if [[ -z "$c" ]]; then
        echo "crontab не найден (пакет cron не установлен?)."
        return 1
    fi
    echo "Разрешаю: $c -l, $c -l -u * (только чтение, без -e/-r/-i)."
    write_sudoers "${USERNAME}-crontab" \
"$USERNAME ALL=(root) NOPASSWD: $c -l
$USERNAME ALL=(root) NOPASSWD: $c -l -u *"
}

# 15. sudoers + обёртка: authorized-keys-show
do_authorized_keys() {
    ask_user || return 1
    local script="/usr/local/bin/authorized-keys-show"
    cat > "$script" <<'EOF'
#!/bin/bash
set -euo pipefail
for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
    [ -f "$f" ] || continue
    echo "=== $f ==="
    cat "$f"
    echo
done
EOF
    chmod 755 "$script"
    echo "Установлен: $script"
    write_sudoers "${USERNAME}-authorized-keys" \
"$USERNAME ALL=(root) NOPASSWD: $script"
}

# ---------- main ----------
need_root

echo "Настройка read-only доступа для ИИ-агента (внешний VPS)."
echo "Текущий пользователь по умолчанию: $USERNAME"
echo "Можно изменить через переменную окружения: USERNAME=имя sudo $0"
echo
read -rp "Продолжить? (y/n): " yn
[[ "$yn" == "y" || "$yn" == "Y" ]] || exit 0

while true; do
    clear
    echo "==========================================================="
    echo "  Agent Permissions — внешний VPS"
    echo "  Пользователь: $USERNAME"
    echo "==========================================================="
    echo
    echo "  1)  Создать/настроить пользователя + группы (adm, systemd-journal, users)"
    echo "  2)  Добавить SSH-ключ в authorized_keys"
    echo "  3)  sudoers: journalctl, ausearch, systemctl status/is-active"
    echo "  4)  sudoers: nginx -t"
    echo "  5)  sudoers: fail2ban-client status"
    echo "  6)  sudoers: ufw status"
    echo "  7)  sudoers: docker logs *"
    echo "  8)  sudoers: docker inspect <container>"
    echo "  9)  Docker → journald (правка /etc/docker/daemon.json)"
    echo " 10)  journald limits (SystemMaxUse / MaxRetentionSec)"
    echo " 11)  Защита .env (chmod 600 root:root)"
    echo " 12)  Быстрый набор: sudoers 3–7, 14, 15 (без user, SSH, journald)"
    echo " 13)  Показать текущее состояние"
    echo " 14)  sudoers: crontab -l -u * (чтение crontab всех пользователей)"
    echo " 15)  sudoers + обёртка: authorized-keys-show (все authorized_keys)"
    echo "  0)  Выход"
    echo
    read -rp "Выбор: " choice
    echo
    case "$choice" in
        1)  do_user ;;
        2)  do_ssh ;;
        3)  do_sudoers_logs ;;
        4)  do_sudoers_nginx ;;
        5)  do_sudoers_fail2ban ;;
        6)  do_sudoers_ufw ;;
        7)  do_sudoers_docker_logs ;;
        8)  do_sudoers_docker_inspect ;;
        9)  do_docker_journald ;;
        10) do_journald_limits ;;
        11) do_secure_env ;;
        12) do_quick_all ;;
        13) do_show ;;
        14) do_sudoers_crontab ;;
        15) do_authorized_keys ;;
        0)  echo "Выход."; exit 0 ;;
        *)  echo "Неверный выбор."; sleep 1; continue ;;
    esac
    echo
    pause
done
