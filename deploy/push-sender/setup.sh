#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Bridge One push sender on an Ubuntu VPS (22.04 / 24.04), as a systemd service that
# runs every minute and restarts by itself. See docs/push-notifications.md.
#
# Run as root from a checkout of the Bridge One app repository:
#   sudo bash deploy/push-sender/setup.sh            # install, or update after git pull
#
# The first time it creates /etc/bridge-one-push/env: put the database link there and copy
# the Firebase service account JSON to /etc/bridge-one-push/service-account.json, then run
# it again (or: systemctl restart bridge-one-push).
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
FLUTTER_DIR="/opt/flutter"
APP_DIR="/opt/bridge-one-push"
CONF_DIR="/etc/bridge-one-push"
SERVICE="bridge-one-push"
RUN_USER="bridgeone-push"

[[ $EUID -eq 0 ]] || { echo "Run as root (sudo)."; exit 1; }
[[ -f "$REPO/bin/push_sender.dart" ]] || { echo "Run from the Bridge One repository (bin/push_sender.dart not found)."; exit 1; }

echo "==> Packages"
apt-get update -qq
apt-get install -y -qq git curl unzip xz-utils ca-certificates >/dev/null

echo "==> Flutter SDK (the app is a Flutter project; the sender itself is plain Dart)"
if [[ ! -x "$FLUTTER_DIR/bin/flutter" ]]; then
  git clone --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi
git config --global --add safe.directory "$FLUTTER_DIR" || true
git config --global --add safe.directory "$REPO" || true
export PATH="$FLUTTER_DIR/bin:$PATH"
flutter --suppress-analytics --version >/dev/null

echo "==> Build"
cd "$REPO"
flutter --suppress-analytics pub get >/dev/null
rm -rf "$APP_DIR.new"
dart build cli -t bin/push_sender.dart -o "$APP_DIR.new"
rm -rf "$APP_DIR"
mv "$APP_DIR.new" "$APP_DIR"

echo "==> User and settings"
id -u "$RUN_USER" >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin "$RUN_USER"
mkdir -p "$CONF_DIR"
if [[ ! -f "$CONF_DIR/env" ]]; then
  cat > "$CONF_DIR/env" <<'EOF'
# The ERP database (the same link as DATABASE_URL in the app's .env, without quotes).
DATABASE_URL=
# The Firebase project's service account key (Firebase Console › Project settings ›
# Service accounts › Generate new private key), copied to this folder.
FIREBASE_SERVICE_ACCOUNT=/etc/bridge-one-push/service-account.json
EOF
fi
chown -R root:"$RUN_USER" "$CONF_DIR"
chmod 750 "$CONF_DIR"
chmod 640 "$CONF_DIR"/*

cat > "/etc/systemd/system/$SERVICE.service" <<EOF
[Unit]
Description=Bridge One push notifications (Firebase)
After=network-online.target
Wants=network-online.target

[Service]
User=$RUN_USER
EnvironmentFile=$CONF_DIR/env
ExecStart=$APP_DIR/bundle/bin/push_sender
Restart=always
RestartSec=30
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload

if ! grep -q '^DATABASE_URL=.\+' "$CONF_DIR/env" || [[ ! -f "$CONF_DIR/service-account.json" ]]; then
  echo
  echo "Almost done. Fill in $CONF_DIR/env (DATABASE_URL) and copy the service account JSON to"
  echo "$CONF_DIR/service-account.json, then run this script again."
  exit 0
fi

echo "==> One test run"
# Read as systemd does (a link with & in it must not go through the shell).
while IFS='=' read -r key value; do
  [[ -z "$key" || "$key" == \#* ]] && continue
  export "$key=$value"
done < "$CONF_DIR/env"
sudo -u "$RUN_USER" --preserve-env=DATABASE_URL,FIREBASE_SERVICE_ACCOUNT "$APP_DIR/bundle/bin/push_sender" --once

systemctl enable --now "$SERVICE" >/dev/null
systemctl restart "$SERVICE"
echo
echo "Running. Log: journalctl -u $SERVICE -f"
