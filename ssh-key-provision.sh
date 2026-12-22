#!/usr/bin/env bash
# ssh-key-provision.sh — интерактивное меню для управления SSH-ключами
#
# Пункты меню:
#   1) Создать ключи и запись в ~/.ssh/config
#   2) Показать созданные ключи (с суффиксом _HOST)
#   3) Показать содержимое ~/.ssh/config
#   4) Удалить ключи и записи из ~/.ssh/config
#   5) Сменить локального пользователя
#   0) Выход
set -euo pipefail

# ─── Справка ─────────────────────────────────────────────────────
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    cat <<'EOF'
ssh-key-provision — интерактивное меню для управления SSH-ключами

Запуск:
  sudo ssh-key-provision

Меню:
  1) Создать ключи и запись в ~/.ssh/config
  2) Показать созданные ключи (с суффиксом _HOST)
  3) Показать содержимое ~/.ssh/config
  4) Удалить ключи и записи из ~/.ssh/config
  5) Сменить локального пользователя
  0) Выход

При создании ключей спрашивает:
  - пользователя на удалённом сервере
  - адрес/хост удалённого сервера
  - SSH-порт
  - типы ключей (ed25519,rsa,ecdsa)
  - комментарий
  - passphrase
  - публикацию .pub через ssh-copy-id
  - alias для ~/.ssh/config

Всегда:
  - имя ключа с суффиксом _<HOST>
  - запись Host <alias> в ~/.ssh/config
  - вывод содержимого .pub в конце (для ручного копирования)
EOF
    exit 0
fi

# ─── Хелперы ─────────────────────────────────────────────────────
die()  { echo "ERROR: $*" >&2; exit 1; }
log()  { echo "==> $*"; }
warn() { echo "WARN: $*" >&2; }

ask() {
    local prompt="$1" default="${2:-}" answer
    if [[ -n "$default" ]]; then
        read -r -p "  $prompt [$default]: " answer
        echo "${answer:-$default}"
    else
        read -r -p "  $prompt: " answer
        echo "$answer"
    fi
}

ask_yesno() {
    local prompt="$1" default="${2:-n}" answer
    local hint="y/N"; [[ "$default" == "y" ]] && hint="Y/n"
    while true; do
        read -r -p "  $prompt [$hint]: " answer
        answer="${answer:-$default}"
        case "${answer,,}" in
            y|yes|д|да) echo 1; return ;;
            n|no|н|нет) echo 0; return ;;
            *) echo "  Введите y или n" >&2 ;;
        esac
    done
}

# ─── Глобальное состояние ────────────────────────────────────────
LOCAL_USER=""
LOCAL_HOME=""
SSH_DIR=""

# ─── Установка локального пользователя ───────────────────────────
# Возвращает: 0 — ok, 1 — пользователя нет, 2 — нет домашнего каталога
set_local_user() {
    local name="$1"
    id "$name" >/dev/null 2>&1 || return 1
    LOCAL_HOME=$(getent passwd "$name" | cut -d: -f6)
    [[ -d "$LOCAL_HOME" ]] || return 2
    LOCAL_USER="$name"
    SSH_DIR="${LOCAL_HOME}/.ssh"
    return 0
}

# ─── Проверка прав ───────────────────────────────────────────────
check_access() {
    local need_write="${1:-0}"
    if [[ ! -d "$SSH_DIR" ]]; then
        if [[ $need_write -eq 1 ]]; then
            warn "Каталог $SSH_DIR не существует — будет создан при создании ключей"
            return 0
        fi
        warn "Каталог $SSH_DIR не существует"
        return 1
    fi
    if [[ ! -r "$SSH_DIR" ]]; then
        warn "Нет прав на чтение $SSH_DIR. Запустите через sudo."
        return 1
    fi
    if [[ $need_write -eq 1 && ! -w "$SSH_DIR" ]]; then
        warn "Нет прав на запись в $SSH_DIR. Запустите через sudo."
        return 1
    fi
    return 0
}

# ─── 1. Создать ключи ───────────────────────────────────────────
do_create() {
    echo ""
    echo "──────── Создание SSH-ключей ────────"
    echo ""

    echo "[1/8] Пользователь на удалённом сервере"
    local REMOTE_USER
    REMOTE_USER=$(ask "Имя")
    [[ -n "$REMOTE_USER" ]] || { warn "Отменено"; return; }
    echo ""

    echo "[2/8] Адрес удалённого сервера"
    local REMOTE_HOST
    REMOTE_HOST=$(ask "IP или hostname")
    [[ -n "$REMOTE_HOST" ]] || { warn "Отменено"; return; }
    echo ""

    echo "[3/8] SSH-порт"
    local REMOTE_PORT
    REMOTE_PORT=$(ask "Порт" "22")
    echo ""

    echo "[4/8] Типы ключей (через запятую: ed25519, rsa, ecdsa)"
    local KEY_TYPES
    KEY_TYPES=$(ask "Типы" "ed25519")
    echo ""

    echo "[5/8] Комментарий ключа"
    local COMMENT
    COMMENT=$(ask "Комментарий" "${REMOTE_USER}@${REMOTE_HOST}")
    echo ""

    echo "[6/8] Passphrase (шифрование ключа на диске)"
    local USE_PASSPHRASE
    USE_PASSPHRASE=$(ask_yesno "Задать passphrase?" "n")
    echo ""

    echo "[7/8] Публикация ключа на сервер"
    local DEPLOY
    DEPLOY=$(ask_yesno "Скопировать .pub через ssh-copy-id?" "n")
    echo ""

    echo "[8/8] Alias для ~/.ssh/config"
    local host_safe="${REMOTE_HOST//[^a-zA-Z0-9._-]/_}"
    local ALIAS
    ALIAS=$(ask "Host alias" "${REMOTE_USER}-${host_safe}")
    echo ""

    echo "──────── Итог ────────"
    echo "  Локальный пользователь:  $LOCAL_USER"
    echo "  Удалённый пользователь:  $REMOTE_USER"
    echo "  Удалённый хост:          $REMOTE_HOST"
    echo "  Порт:                    $REMOTE_PORT"
    echo "  Типы ключей:             $KEY_TYPES"
    echo "  Комментарий:             $COMMENT"
    echo "  Passphrase:              $([[ $USE_PASSPHRASE -eq 1 ]] && echo "да" || echo "нет")"
    echo "  Deploy:                  $([[ $DEPLOY -eq 1 ]] && echo "да" || echo "нет")"
    echo "  Host alias:              $ALIAS"
    echo ""
    local confirm
    read -r -p "Продолжить? [Y/n]: " confirm
    confirm="${confirm:-y}"
    [[ "${confirm,,}" =~ ^(n|no|н|нет)$ ]] && { log "Отменено"; return; }

    # Валидация типов
    local -a TYPES
    IFS=',' read -ra TYPES <<< "$KEY_TYPES"
    local i t
    for i in "${!TYPES[@]}"; do
        TYPES[$i]=$(echo "${TYPES[$i]}" | tr -d '[:space:]')
    done
    for t in "${TYPES[@]}"; do
        case "$t" in ed25519|rsa|ecdsa) ;; *) die "Неподдерживаемый тип ключа: $t";; esac
    done
    [[ ${#TYPES[@]} -gt 0 ]] || { warn "Не задано ни одного типа ключа"; return; }

    # Права
    local NEED_CHOWN=0
    if [[ $EUID -eq 0 ]]; then
        NEED_CHOWN=1
    else
        [[ "$(id -un)" == "$LOCAL_USER" ]] || die "Запустите от '$LOCAL_USER' или от root"
    fi

    # Расчёт путей
    local HOST_SAFE="${REMOTE_HOST//[^a-zA-Z0-9._-]/_}"
    local -a KEYS=()
    local fname outfile
    for t in "${TYPES[@]}"; do
        fname="id_${t}_${REMOTE_USER}_${HOST_SAFE}"
        outfile="${SSH_DIR}/${fname}"
        if [[ -e "$outfile" ]]; then
            local ow
            ow=$(ask_yesno "Ключ $outfile уже существует. Перезаписать?" "n")
            [[ $ow -eq 1 ]] || { log "Отменено"; return; }
            rm -f "$outfile" "${outfile}.pub"
        fi
        KEYS+=("$fname")
    done

    # Создание .ssh
    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"
    [[ $NEED_CHOWN -eq 1 ]] && chown "$LOCAL_USER:$LOCAL_USER" "$SSH_DIR"

    # Генерация
    local -a targs
    for i in "${!TYPES[@]}"; do
        t="${TYPES[$i]}"
        outfile="${SSH_DIR}/${KEYS[$i]}"
        case "$t" in
            ed25519) targs=(-t ed25519) ;;
            rsa)     targs=(-t rsa -b 4096) ;;
            ecdsa)   targs=(-t ecdsa -b 521) ;;
        esac
        log "Генерирую $t: $outfile"
        if [[ $USE_PASSPHRASE -eq 1 ]]; then
            ssh-keygen "${targs[@]}" -C "$COMMENT" -f "$outfile"
        else
            ssh-keygen "${targs[@]}" -C "$COMMENT" -f "$outfile" -N ""
        fi
        chmod 600 "$outfile"
        chmod 644 "${outfile}.pub"
        [[ $NEED_CHOWN -eq 1 ]] && chown "$LOCAL_USER:$LOCAL_USER" "$outfile" "${outfile}.pub"
    done

    # ~/.ssh/config
    local CONFIG="${SSH_DIR}/config"
    if [[ -f "$CONFIG" ]] && grep -qE "^Host[[:space:]]+${ALIAS}([[:space:]]|$)" "$CONFIG"; then
        warn "Host '$ALIAS' уже есть в $CONFIG — пропускаю"
    else
        log "Добавляю Host '$ALIAS' в $CONFIG"
        {
            echo ""
            echo "Host $ALIAS"
            echo "    HostName $REMOTE_HOST"
            echo "    User $REMOTE_USER"
            echo "    Port $REMOTE_PORT"
            for f in "${KEYS[@]}"; do
                echo "    IdentityFile ${SSH_DIR}/${f}"
            done
            echo "    IdentitiesOnly yes"
        } >> "$CONFIG"
        chmod 600 "$CONFIG"
        [[ $NEED_CHOWN -eq 1 ]] && chown "$LOCAL_USER:$LOCAL_USER" "$CONFIG"
    fi

    # Deploy
    if [[ $DEPLOY -eq 1 ]]; then
        for f in "${KEYS[@]}"; do
            local pub="${SSH_DIR}/${f}.pub"
            log "Публикую $pub -> ${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_PORT}"
            if [[ $NEED_CHOWN -eq 1 ]]; then
                sudo -u "$LOCAL_USER" -H ssh-copy-id -i "$pub" -p "$REMOTE_PORT" \
                    "${REMOTE_USER}@${REMOTE_HOST}" || warn "ssh-copy-id не удался для $pub"
            else
                ssh-copy-id -i "$pub" -p "$REMOTE_PORT" \
                    "${REMOTE_USER}@${REMOTE_HOST}" || warn "ssh-copy-id не удался для $pub"
            fi
        done
    fi

    # Итог
    echo ""
    echo "════════════════════════════════════════════"
    echo "  Готово"
    echo "════════════════════════════════════════════"
    for f in "${KEYS[@]}"; do
        echo "  Ключ:  ${SSH_DIR}/${f}"
        echo "  Pub:   ${SSH_DIR}/${f}.pub"
        echo "  ── Публичный ключ (скопируй на сервер в authorized_keys) ──"
        sed 's/^/  /' "${SSH_DIR}/${f}.pub"
        echo ""
    done
    echo "Подключение:"
    echo "  ssh ${ALIAS}"
    echo "  # или напрямую:"
    echo "  ssh -i ${SSH_DIR}/${KEYS[0]} -p ${REMOTE_PORT} ${REMOTE_USER}@${REMOTE_HOST}"
    echo ""
    echo "Напоминание на удалённом сервере (${REMOTE_HOST}):"
    echo "  chmod 700  /home/${REMOTE_USER}/.ssh"
    echo "  chmod 600  /home/${REMOTE_USER}/.ssh/authorized_keys"
    echo "  chmod go-w /home/${REMOTE_USER}"
    echo ""
}

# ─── 2. Показать созданные ключи ─────────────────────────────────
do_list_keys() {
    echo ""
    echo "──────── Созданные ключи (с суффиксом _HOST) ────────"
    if ! check_access 0; then
        echo ""
        return
    fi
    local found=0
    local f base fp comment config hostname
    config="${SSH_DIR}/config"
    for f in "$SSH_DIR"/id_*; do
        [[ -f "$f" ]] || continue
        base=$(basename "$f")
        [[ "$base" == *.pub ]] && continue
        if [[ "$base" =~ ^id_(ed25519|rsa|ecdsa|dsa|ecdsa-sk|ed25519-sk)_.+_.+$ ]]; then
            found=1
            fp=$(ssh-keygen -lf "$f" 2>/dev/null | awk '{print $2}' || echo "?")
            comment=$(ssh-keygen -lf "$f" 2>/dev/null | awk '{print $3, $4, $5}' | sed 's/ *$//' || echo "?")
            echo "  Файл:        $f"
            echo "  Отпечаток:   ${fp:-?}"
            echo "  Комментарий: ${comment:-?}"
            if [[ -f "${f}.pub" ]]; then
                echo "  Pub:         ${f}.pub"
            else
                echo "  Pub:         (отсутствует)"
            fi
            if [[ -f "$config" ]] && grep -qF "IdentityFile ${f}" "$config"; then
                hostname=$(grep -B10 -F "IdentityFile ${f}" "$config" | grep -E "^Host[[:space:]]" | tail -1 | awk '{print $2}')
                echo "  Host в config: ${hostname:-?}"
            else
                echo "  Host в config: (не найден)"
            fi
            echo ""
        fi
    done
    if [[ $found -eq 0 ]]; then
        echo "  Ключей с суффиксом _HOST не найдено."
        echo ""
    fi
}

# ─── 3. Показать config ──────────────────────────────────────────
do_list_config() {
    echo ""
    echo "──────── Содержимое ${SSH_DIR}/config ────────"
    if ! check_access 0; then
        echo ""
        return
    fi
    local config="${SSH_DIR}/config"
    if [[ ! -f "$config" ]]; then
        echo "  Файл $config не существует."
        echo ""
        return
    fi
    echo ""
    sed 's/^/  /' "$config"
    echo ""
}

# ─── 4. Удалить ключи и записи из config ────────────────────────
do_delete() {
    echo ""
    echo "──────── Удаление ключей и записей из config ────────"
    if ! check_access 1; then
        echo ""
        return
    fi

    local -a KEYS=()
    local f base
    for f in "$SSH_DIR"/id_*; do
        [[ -f "$f" ]] || continue
        base=$(basename "$f")
        [[ "$base" == *.pub ]] && continue
        if [[ "$base" =~ ^id_(ed25519|rsa|ecdsa|dsa|ecdsa-sk|ed25519-sk)_.+_.+$ ]]; then
            KEYS+=("$f")
        fi
    done

    if [[ ${#KEYS[@]} -eq 0 ]]; then
        echo "  Ключей с суффиксом _HOST не найдено. Нечего удалять."
        echo ""
        return
    fi

    echo "  Найденные ключи:"
    echo ""
    local i=1
    for f in "${KEYS[@]}"; do
        base=$(basename "$f")
        echo "    $i) $base"
        i=$((i+1))
    done
    echo ""
    echo "    0) Отмена"
    echo "    a) Удалить все"
    echo ""

    local choice
    read -r -p "  Выбор (номер, 'a' для всех, '0' для отмены): " choice

    local -a TO_DELETE=()
    case "$choice" in
        0|"") log "Отменено"; return ;;
        a|A) TO_DELETE=("${KEYS[@]}") ;;
        *)
            local -a nums
            IFS=',' read -ra nums <<< "$choice"
            local n
            for n in "${nums[@]}"; do
                n=$(echo "$n" | tr -d '[:space:]')
                if [[ "$n" =~ ^[0-9]+$ ]] && [[ $n -ge 1 && $n -le ${#KEYS[@]} ]]; then
                    TO_DELETE+=("${KEYS[$((n-1))]}")
                else
                    warn "Пропускаю некорректный номер: $n"
                fi
            done
            ;;
    esac

    if [[ ${#TO_DELETE[@]} -eq 0 ]]; then
        log "Ничего не выбрано — отмена"
        return
    fi

    echo ""
    echo "  Будут удалены:"
    for f in "${TO_DELETE[@]}"; do
        echo "    - $(basename "$f")"
    done
    echo ""
    local confirm
    confirm=$(ask_yesno "Удалить перечисленные ключи и их записи в config?" "n")
    [[ $confirm -eq 1 ]] || { log "Отменено"; return; }

    local config="${SSH_DIR}/config"
    for f in "${TO_DELETE[@]}"; do
        log "Удаляю ключ: $f"
        rm -f "$f" "${f}.pub"
        if [[ -f "$config" ]] && grep -qF "IdentityFile ${f}" "$config"; then
            if command -v python3 >/dev/null 2>&1; then
                python3 - "$config" "$f" <<'PYEOF'
import sys, re
config_file, key_path = sys.argv[1], sys.argv[2]
with open(config_file, 'r') as fp:
    content = fp.read()
blocks = re.split(r'(?=^Host[ \t])', content, flags=re.M)
result = []
for block in blocks:
    if not block.strip():
        result.append(block)
        continue
    if key_path in block:
        lines = block.split('\n')
        new_lines = [l for l in lines if not (l.strip().startswith('IdentityFile') and key_path in l)]
        new_block = '\n'.join(new_lines)
        if 'IdentityFile' in new_block:
            result.append(new_block)
    else:
        result.append(block)
with open(config_file, 'w') as fp:
    fp.write(''.join(result))
PYEOF
                log "Запись Host для $(basename "$f") удалена из $config"
            else
                warn "python3 не найден — удаляю только строку IdentityFile"
                sed -i "\|IdentityFile ${f}|d" "$config"
                log "Строка IdentityFile удалена из $config (блок Host остался)"
            fi
        fi
    done

    echo ""
    log "Готово. Удалено ключей: ${#TO_DELETE[@]}"
    echo ""
}

# ─── 5. Сменить локального пользователя ──────────────────────────
do_change_user() {
    echo ""
    echo "──────── Смена локального пользователя ────────"
    echo "  Текущий: $LOCAL_USER ($SSH_DIR)"
    echo ""
    local new_user
    new_user=$(ask "Новый локальный пользователь" "$LOCAL_USER")
    [[ -n "$new_user" ]] || { log "Отменено"; return; }
    if set_local_user "$new_user"; then
        log "Локальный пользователь: $LOCAL_USER"
        log "SSH каталог: $SSH_DIR"
    else
        warn "Не удалось переключиться на '$new_user' (нет пользователя или домашнего каталога)"
    fi
    echo ""
}

# ─── Главное меню ────────────────────────────────────────────────
menu_main() {
    echo ""
    echo "════════════════════════════════════════════"
    echo "  SSH Key Provision — меню"
    echo "  Локальный пользователь: $LOCAL_USER"
    echo "  SSH каталог: $SSH_DIR"
    echo "════════════════════════════════════════════"
    echo "  1) Создать ключи и запись в ~/.ssh/config"
    echo "  2) Показать созданные ключи (с суффиксом _HOST)"
    echo "  3) Показать содержимое ~/.ssh/config"
    echo "  4) Удалить ключи и записи из ~/.ssh/config"
    echo "  5) Сменить локального пользователя"
    echo "  0) Выход"
    echo ""
    local choice
    read -r -p "Выбор: " choice
    echo ""
    case "$choice" in
        1) do_create ;;
        2) do_list_keys ;;
        3) do_list_config ;;
        4) do_delete ;;
        5) do_change_user ;;
        0|q|Q) log "Выход."; exit 0 ;;
        *) warn "Неизвестный пункт: $choice" ;;
    esac
}

# ─── Точка входа ─────────────────────────────────────────────────
main() {
    local default_user="${SUDO_USER:-}"

    if [[ -z "$default_user" ]]; then
        if [[ $EUID -eq 0 ]]; then
            echo "Скрипт запущен от root (SUDO_USER не задан)."
            echo "Укажи локального пользователя — владельца ключей (не root, если не нужно в /root/.ssh)."
            default_user=$(ask "Локальный пользователь" "")
            [[ -n "$default_user" ]] || die "Пользователь не указан"
        else
            default_user="$(id -un)"
        fi
    fi

    if ! set_local_user "$default_user"; then
        die "Не удалось установить локального пользователя: $default_user"
    fi

    if [[ "$LOCAL_USER" == "root" ]]; then
        warn "Выбран root — ключи будут в /root/.ssh. Сменить можно в пункте 5 меню."
    fi

    while true; do
        menu_main
    done
}

main "$@"
