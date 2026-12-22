#!/usr/bin/env bash
# ssh-key-provision.sh — интерактивный выпуск SSH-ключей
#
# Всегда:
#   - имя ключа с суффиксом _<HOST> (избегает коллизий между хостами)
#   - запись Host в ~/.ssh/config
#
# Интерактивно спрашивает:
#   - локального пользователя (владельца ключа)
#   - пользователя на удалённом сервере
#   - адрес/хост удалённого сервера
#   - SSH-порт
#   - типы ключей (ed25519 / rsa / ecdsa — через запятую)
#   - комментарий
#   - passphrase
#   - деплой через ssh-copy-id
#   - alias для ~/.ssh/config
set -euo pipefail

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    cat <<'EOF'
ssh-key-provision — интерактивный выпуск SSH-ключей

Запуск:
  sudo ssh-key-provision

Скрипт спрашивает:
  - локального пользователя (владельца ключа)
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

echo ""
echo "════════════════════════════════════════════"
echo "  SSH Key Provision (интерактивный)"
echo "════════════════════════════════════════════"
echo ""

# ─── 1. Локальный пользователь ────────────────────────────────────
echo "[1/9] Локальный пользователь (владелец ключа)"
default_local="${SUDO_USER:-$(id -un)}"
LOCAL_USER=$(ask "Имя" "$default_local")
id "$LOCAL_USER" >/dev/null 2>&1 || die "Локальный пользователь '$LOCAL_USER' не существует"
echo ""

# ─── 2. Удалённый пользователь ────────────────────────────────────
echo "[2/9] Пользователь на удалённом сервере"
REMOTE_USER=$(ask "Имя")
[[ -n "$REMOTE_USER" ]] || die "REMOTE_USER обязателен"
echo ""

# ─── 3. Удалённый хост ────────────────────────────────────────────
echo "[3/9] Адрес удалённого сервера"
REMOTE_HOST=$(ask "IP или hostname")
[[ -n "$REMOTE_HOST" ]] || die "REMOTE_HOST обязателен"
echo ""

# ─── 4. SSH-порт ──────────────────────────────────────────────────
echo "[4/9] SSH-порт"
REMOTE_PORT=$(ask "Порт" "22")
echo ""

# ─── 5. Типы ключей ───────────────────────────────────────────────
echo "[5/9] Типы ключей (через запятую: ed25519, rsa, ecdsa)"
KEY_TYPES=$(ask "Типы" "ed25519")
echo ""

# ─── 6. Комментарий ───────────────────────────────────────────────
echo "[6/9] Комментарий ключа"
default_comment="${REMOTE_USER}@${REMOTE_HOST}"
COMMENT=$(ask "Комментарий" "$default_comment")
echo ""

# ─── 7. Passphrase ────────────────────────────────────────────────
echo "[7/9] Passphrase (шифрование ключа на диске)"
USE_PASSPHRASE=$(ask_yesno "Задать passphrase?" "n")
echo ""

# ─── 8. Deploy ────────────────────────────────────────────────────
echo "[8/9] Публикация ключа на сервер"
DEPLOY=$(ask_yesno "Скопировать .pub через ssh-copy-id?" "n")
echo ""

# ─── 9. Alias в ~/.ssh/config ─────────────────────────────────────
echo "[9/9] Alias для ~/.ssh/config"
host_safe="${REMOTE_HOST//[^a-zA-Z0-9._-]/_}"
default_alias="${REMOTE_USER}-${host_safe}"
ALIAS=$(ask "Host alias" "$default_alias")
echo ""

# ─── Итог и подтверждение ─────────────────────────────────────────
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
read -r -p "Продолжить? [Y/n]: " confirm
confirm="${confirm:-y}"
[[ "${confirm,,}" =~ ^(n|no|н|нет)$ ]] && die "Отменено пользователем"

# ─── Валидация типов ключей ───────────────────────────────────────
IFS=',' read -ra TYPES <<< "$KEY_TYPES"
for i in "${!TYPES[@]}"; do
    TYPES[$i]=$(echo "${TYPES[$i]}" | tr -d '[:space:]')
done
for t in "${TYPES[@]}"; do
    case "$t" in ed25519|rsa|ecdsa) ;; *) die "Неподдерживаемый тип ключа: $t";; esac
done
[[ ${#TYPES[@]} -gt 0 ]] || die "Не задано ни одного типа ключа"

# ─── Права и владелец ─────────────────────────────────────────────
LOCAL_HOME=$(getent passwd "$LOCAL_USER" | cut -d: -f6)
[[ -d "$LOCAL_HOME" ]] || die "Домашний каталог не найден: $LOCAL_HOME"
SSH_DIR="${LOCAL_HOME}/.ssh"

if [[ $EUID -eq 0 ]]; then
    NEED_CHOWN=1
else
    NEED_CHOWN=0
    [[ "$(id -un)" == "$LOCAL_USER" ]] || die "Запустите от '$LOCAL_USER' или от root (сейчас: $(id -un))"
fi

# ─── Расчёт путей (всегда с суффиксом _HOST) ──────────────────────
HOST_SAFE="${REMOTE_HOST//[^a-zA-Z0-9._-]/_}"
declare -a KEYS=()
for t in "${TYPES[@]}"; do
    fname="id_${t}_${REMOTE_USER}_${HOST_SAFE}"
    outfile="${SSH_DIR}/${fname}"
    if [[ -e "$outfile" ]]; then
        ow=$(ask_yesno "Ключ $outfile уже существует. Перезаписать?" "n")
        [[ $ow -eq 1 ]] || die "Отменено пользователем"
        rm -f "$outfile" "${outfile}.pub"
    fi
    KEYS+=("$fname")
done

# ─── Создание .ssh ────────────────────────────────────────────────
mkdir -p "$SSH_DIR"
chmod 700 "$SSH_DIR"
[[ $NEED_CHOWN -eq 1 ]] && chown "$LOCAL_USER:$LOCAL_USER" "$SSH_DIR"

# ─── Генерация ────────────────────────────────────────────────────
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

# ─── ~/.ssh/config (всегда) ───────────────────────────────────────
CONFIG="${SSH_DIR}/config"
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

# ─── Deploy (опционально) ─────────────────────────────────────────
if [[ $DEPLOY -eq 1 ]]; then
    for f in "${KEYS[@]}"; do
        pub="${SSH_DIR}/${f}.pub"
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

# ─── Итог ─────────────────────────────────────────────────────────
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
echo ""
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
