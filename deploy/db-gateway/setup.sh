#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Bridge One database gateway on the VPS: the app sends its queries here (HTTPS) instead of to
# the database, so the database password stays on this server. A systemd service on
# 127.0.0.1:3110 behind the server's nginx, with a Let's Encrypt certificate.
#
# Run as root from a checkout of the Bridge One app repository (after the push sender's setup,
# whose Flutter SDK and database link it reuses):
#   bash deploy/db-gateway/setup.sh                  # address: this server's own name
#   GATEWAY_HOST=api.example.com bash deploy/db-gateway/setup.sh
# Again after `git pull` to update. Other sites on this nginx are not touched.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
FLUTTER_DIR="/opt/flutter"
APP_DIR="/opt/bridge-one-gateway"
CONF_DIR="/etc/bridge-one-gateway"
SERVICE="bridge-one-gateway"
RUN_USER="bridgeone-gateway"
PORT="${PORT:-3110}"
SITE="/etc/nginx/sites-available/$SERVICE"
HOST="${GATEWAY_HOST:-$(hostname -f)}"

[[ $EUID -eq 0 ]] || { echo "Run as root (sudo)."; exit 1; }
[[ -f "$REPO/bin/db_gateway.dart" ]] || { echo "Run from the Bridge One repository (bin/db_gateway.dart not found)."; exit 1; }
[[ -x "$FLUTTER_DIR/bin/flutter" ]] || { echo "Flutter SDK missing: run deploy/push-sender/setup.sh first."; exit 1; }
command -v nginx >/dev/null || { echo "nginx is not installed."; exit 1; }
command -v certbot >/dev/null || { echo "certbot is not installed."; exit 1; }

echo "==> Address: https://$HOST"

echo "==> Build"
export PATH="$FLUTTER_DIR/bin:$PATH"
cd "$REPO"
flutter --suppress-analytics pub get >/dev/null
rm -rf "$APP_DIR.new"
dart build cli -t bin/db_gateway.dart -o "$APP_DIR.new"

echo "==> User and settings"
id -u "$RUN_USER" >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin "$RUN_USER"
mkdir -p "$CONF_DIR"
if [[ ! -f "$CONF_DIR/env" ]]; then
  # The database link from the push sender's settings; a new random secret for the tokens.
  DB_LINE="$(grep -m1 '^DATABASE_URL=' /etc/bridge-one-push/env 2>/dev/null || echo 'DATABASE_URL=')"
  {
    echo "# The ERP database (the same link as DATABASE_URL in the app's .env, without quotes)."
    echo "$DB_LINE"
    echo "# Signs the app's login tokens. Changing it signs everyone out."
    echo "GATEWAY_SECRET=$(openssl rand -hex 32)"
    echo "PORT=$PORT"
  } > "$CONF_DIR/env"
fi
chown -R root:"$RUN_USER" "$CONF_DIR"
chmod 750 "$CONF_DIR"
chmod 640 "$CONF_DIR"/env
grep -q '^DATABASE_URL=.\+' "$CONF_DIR/env" || { echo "Put the database link in $CONF_DIR/env (DATABASE_URL=...), then run this again."; exit 1; }
PORT="$(grep -m1 '^PORT=' "$CONF_DIR/env" | cut -d= -f2)"

echo "==> Service"
if ! systemctl is-active --quiet "$SERVICE" && ss -tln | grep -q ":$PORT "; then
  echo "Port $PORT is taken by another program. Set PORT=... in $CONF_DIR/env and run this again."
  exit 1
fi
rm -rf "$APP_DIR"
mv "$APP_DIR.new" "$APP_DIR"
cat > "/etc/systemd/system/$SERVICE.service" <<EOF
[Unit]
Description=Bridge One database gateway
After=network-online.target
Wants=network-online.target

[Service]
User=$RUN_USER
EnvironmentFile=$CONF_DIR/env
ExecStart=$APP_DIR/bundle/bin/db_gateway
Restart=always
RestartSec=5
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable "$SERVICE" >/dev/null
systemctl restart "$SERVICE"
for _ in $(seq 1 20); do
  curl -fs "http://127.0.0.1:$PORT/v1/health" >/dev/null && break
  sleep 1
done
curl -fs "http://127.0.0.1:$PORT/v1/health" >/dev/null || { echo "The gateway did not start. Log: journalctl -u $SERVICE -n 50"; exit 1; }

echo "==> nginx"
if [[ ! -f "$SITE" ]]; then
  cat > "$SITE" <<EOF
# Bridge One database gateway (deploy/db-gateway/setup.sh).
server {
    listen 80;
    listen [::]:80;
    server_name $HOST;

    client_max_body_size 8m;

    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 60s;
    }
}
EOF
  ln -sf "$SITE" "/etc/nginx/sites-enabled/$SERVICE"
  if ! nginx -t 2>/dev/null; then
    rm -f "/etc/nginx/sites-enabled/$SERVICE" "$SITE"
    nginx -t
    echo "nginx refused the new site; nothing was changed."
    exit 1
  fi
  systemctl reload nginx
fi

echo "==> HTTPS certificate"
if [[ ! -d "/etc/letsencrypt/live/$HOST" ]]; then
  certbot --nginx -d "$HOST" --non-interactive --agree-tos --redirect --register-unsafely-without-email
fi

echo "==> Check"
if curl -fs "https://$HOST/v1/health" >/dev/null; then
  echo
  echo "Running: https://$HOST  (put GATEWAY_URL=https://$HOST in the app's .env)"
  echo "Log: journalctl -u $SERVICE -f"
else
  echo "The gateway runs, but https://$HOST does not answer yet. Check: nginx -t; journalctl -u $SERVICE -n 50"
  exit 1
fi
