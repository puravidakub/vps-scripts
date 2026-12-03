#!/bin/bash
set -euo pipefail

if (( EUID != 0 )); then
    echo 'Запусти скрипт через sudo.' >&2
    exit 1
fi

if (( $# != 1 )) || [[ ! "$1" =~ ^[0-9]{1,5}$ ]]; then
    echo 'Использование: sudo bash change_ssh_port.sh НОВЫЙ_ПОРТ' >&2
    exit 1
fi

port=$((10#$1))
if (( port < 1 || port > 65535 )); then
    echo 'Порт должен быть от 1 до 65535.' >&2
    exit 1
fi

config=/etc/ssh/sshd_config.d/90-vps-ssh-port.conf

if [[ -e "$config" ]]; then
    echo "Файл уже существует: $config. Скрипт не будет его перезаписывать." >&2
    exit 1
fi

effective=$(sshd -T)
mapfile -t current_ports < <(awk '$1 == "port" {print $2}' <<< "$effective")

for current in "${current_ports[@]}"; do
    if [[ "$current" == "$port" ]]; then
        echo "Порт $port уже указан в конфигурации SSH."
        exit 0
    fi
done

# Сохраняем текущие порты, включая 22, если он задан по умолчанию.
{
    printf 'Port %s\n' "${current_ports[@]}"
    printf 'Port %s\n' "$port"
} > "$config"

if ! sshd -t || ! sshd -T | grep -Fx "port $port" >/dev/null; then
    rm -f "$config"
    echo 'Новая конфигурация не прошла проверку. SSH не перезагружен.' >&2
    exit 1
fi

if command -v ufw >/dev/null &&
   LC_ALL=C ufw status | grep '^Status: active$' >/dev/null; then
    if ! ufw allow "$port/tcp"; then
        rm -f "$config"
        echo 'Не удалось открыть порт в UFW. SSH не перезагружен.' >&2
        exit 1
    fi
fi

if ! systemctl reload ssh || ! ss -H -ltn "sport = :$port" | grep . >/dev/null; then
    rm -f "$config"
    systemctl reload ssh || true
    echo 'Новый порт не заработал. Изменение конфигурации отменено.' >&2
    exit 1
fi

echo "SSH слушает новый порт $port. Старый порт оставлен."
echo 'Не закрывай текущую сессию, пока не проверишь новый вход.'
