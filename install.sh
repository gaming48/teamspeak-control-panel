#!/usr/bin/env bash
# TeamSpeak 3 safe installer/updater for Ubuntu 22.04 LTS (amd64).
set -Eeuo pipefail
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

readonly TS3_VERSION="3.13.9"
readonly SERVER_DIR="/opt/teamspeak3-server"
readonly SERVICE="teamspeak"
readonly BACKUP_DIR="/var/backups/teamspeak"
readonly MENU_URL="https://raw.githubusercontent.com/gaming48/teamspeak-control-panel/main/teamspeak-menu"
readonly ARCHIVE_URL="https://files.teamspeak-services.com/releases/server/${TS3_VERSION}/teamspeak3-server_linux_amd64-${TS3_VERSION}.tar.bz2"

log(){ printf '\n[TS3] %s\n' "$*"; }
die(){ printf '\n[ОШИБКА] %s\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "Запусти от root: sudo -i, затем команду установщика."
[[ -r /etc/os-release ]] || die "Не удалось определить ОС."
. /etc/os-release
[[ "${ID:-}" == ubuntu && "${TS3_VERSION_ID:-}" == "22.04" ]] || die "Поддерживается только Ubuntu 22.04 LTS."
[[ "$(dpkg --print-architecture)" == amd64 ]] || die "Поддерживается только архитектура amd64."

# Avoid silently taking over an unrelated or differently configured TeamSpeak service.
unit_file="/etc/systemd/system/${SERVICE}.service"
service_present=0
[[ -e "$unit_file" ]] && service_present=1
dir_present=0
[[ -d "$SERVER_DIR" ]] && dir_present=1
if (( service_present != dir_present )); then
  die "Найдена только одна часть старой установки (служба или каталог). Ничего не изменено. Нужна ручная проверка."
fi
if (( service_present )); then
  systemctl cat "$SERVICE" >/dev/null 2>&1 || die "Служба teamspeak найдена не как ожидаемый systemd unit. Ничего не изменено."
  grep -Fq "$SERVER_DIR" "$unit_file" || die "Существующая служба использует другой каталог. Автоматическое переустройство остановлено ради сохранности данных."
  id teamspeak >/dev/null 2>&1 || die "В unit-файле teamspeak.service есть каталог установки, но системный пользователь teamspeak отсутствует. Ничего не изменено."
fi

log "Обновление индексов и пакетов Ubuntu..."
apt-get update
apt-get -y full-upgrade
apt-get install -y ca-certificates curl tar bzip2 rsync python3

log "Загрузка официального TeamSpeak 3 Server ${TS3_VERSION}..."
tmp="$(mktemp -d)"
was_active=0
cleanup(){
  if (( was_active )) && ! systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
    systemctl start "$SERVICE" >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
curl -fL --retry 3 --connect-timeout 20 "$ARCHIVE_URL" -o "$tmp/ts3.tar.bz2"
tar -tjf "$tmp/ts3.tar.bz2" >/dev/null || die "Архив TeamSpeak повреждён или имеет неверный формат."
mkdir "$tmp/server"
tar -xjf "$tmp/ts3.tar.bz2" --strip-components=1 -C "$tmp/server"
[[ -x "$tmp/server/ts3server" && -x "$tmp/server/ts3server_startscript.sh" ]] || die "В архиве отсутствуют ожидаемые файлы сервера."

if (( service_present )); then
  log "Обнаружена управляемая установка. Останавливаем службу для согласованной резервной копии..."
  systemctl is-active --quiet "$SERVICE" && was_active=1
  systemctl stop "$SERVICE"
  stamp="$(date +%Y%m%d-%H%M%S)"
  install -d -m 700 "$BACKUP_DIR"
  backup="$BACKUP_DIR/pre-update-$stamp.tar.gz"
  tar -czf "$backup" -C /opt teamspeak3-server
  tar -czf "$BACKUP_DIR/pre-update-$stamp-service.tar.gz" -C / etc/systemd/system/teamspeak.service
  tar -tzf "$backup" >/dev/null || die "Проверка резервной копии не пройдена. Исходные данные сохранены; служба остановлена."
  log "Резервная копия: $backup"
  log "Обновляем исполняемые файлы, сохраняя БД, файлы, журналы, конфигурацию и лицензии..."
  rsync -a --chown=teamspeak:teamspeak \
    --exclude='ts3server.sqlitedb*' --exclude='files/' --exclude='logs/' \
    --exclude='query_ip_whitelist.txt' --exclude='query_ip_blacklist.txt' \
    --exclude='licensekey.dat' --exclude='ts3server.ini' \
    --exclude='.ts3server_license_accepted' \
    "$tmp/server/" "$SERVER_DIR/"
else
  log "Чистая установка..."
  if ! id teamspeak >/dev/null 2>&1; then
    useradd --system --home-dir "$SERVER_DIR" --create-home --shell /usr/sbin/nologin teamspeak
  fi
  install -d -o teamspeak -g teamspeak -m 750 "$SERVER_DIR"
  rsync -a --chown=teamspeak:teamspeak "$tmp/server/" "$SERVER_DIR/"
  install -o teamspeak -g teamspeak -m 640 /dev/null "$SERVER_DIR/.ts3server_license_accepted"
  cat > "$unit_file" <<'UNIT'
[Unit]
Description=TeamSpeak 3 Server
Wants=network-online.target
After=network-online.target

[Service]
Type=forking
User=teamspeak
Group=teamspeak
WorkingDirectory=/opt/teamspeak3-server
ExecStart=/opt/teamspeak3-server/ts3server_startscript.sh start
ExecStop=/opt/teamspeak3-server/ts3server_startscript.sh stop
PIDFile=/opt/teamspeak3-server/ts3server.pid
Restart=on-failure
RestartSec=5
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable "$SERVICE"
fi

log "Установка консольной панели (18 функций)..."
curl -fL --retry 3 --connect-timeout 20 "$MENU_URL" -o "$tmp/teamspeak-menu"
python3 -m py_compile "$tmp/teamspeak-menu" || die "Проверка Python панели не пройдена."
install -o root -g root -m 755 "$tmp/teamspeak-menu" /usr/local/sbin/teamspeak-menu
ln -sfn /usr/local/sbin/teamspeak-menu /usr/local/sbin/tsmenu

# Open only public service ports, and only if UFW is already enabled.
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow 9987/udp
  ufw allow 30033/tcp
fi

log "Запуск и проверка systemd..."
systemctl daemon-reload
systemctl enable "$SERVICE"
if (( ! service_present || was_active )); then
  systemctl restart "$SERVICE"
  sleep 3
  systemctl --no-pager --full status "$SERVICE" || true
  systemctl is-active --quiet "$SERVICE" || die "TeamSpeak не перешёл в active. Резервная копия при обновлении сохранена."
else
  log "До обновления служба была остановлена — оставляем её остановленной."
fi

log "Готово. Запуск панели: teamspeak-menu (или tsmenu)"
log "ServerQuery оставлен на стандартном TCP 10011; правило публичного открытия порта не добавлялось."
log "Данные первого запуска ServerQuery смотри: journalctl -u teamspeak -n 100 --no-pager"
log "Важно: при обновлении существующая база и конфигурация сохраняются; старые файлы автоматически не удаляются."
