#!/usr/bin/env bash
# Configura Nginx + certificado Let's Encrypt para o IP da VPS e o CORS do JustDoIt.
# Uso (na VPS, na pasta onde estão este script e nginx.conf):  sudo bash setup-https-ip.sh
# Normalmente executado pelo workflow .github/workflows/setup-https-ip.yml.
# Idempotente: pode ser rodado de novo sem problema.
set -euo pipefail

IP=137.131.139.107
SITE=/etc/nginx/sites-available/justdoit
CONF_SRC="$(dirname "$0")/nginx.conf"
ENV_FILE="${ENV_FILE:-/opt/justdoit/.env}"
CERT_DIR=/etc/letsencrypt/live/$IP

[ "$(id -u)" -eq 0 ] || { echo "Rode com sudo: sudo bash $0"; exit 1; }
[ -f "$CONF_SRC" ] || { echo "nginx.conf não encontrado ao lado do script"; exit 1; }

echo "==> 1/6 Certbot (precisa ser >= 5.4)"
ver_ok() { command -v certbot >/dev/null && certbot --version 2>&1 | awk '{split($2,v,"."); exit !(v[1]>5 || (v[1]==5 && v[2]>=4))}'; }
if ! ver_ok; then
  apt-get remove -y certbot python3-certbot-nginx >/dev/null 2>&1 || true
  snap install --classic certbot
  ln -sf /snap/bin/certbot /usr/bin/certbot
fi
certbot --version

echo "==> 2/6 Desativando sites antigos do duckdns"
mkdir -p /root/nginx-backup
for f in /etc/nginx/sites-enabled/*; do
  [ -e "$f" ] || continue
  [ "$(basename "$f")" = justdoit ] && continue
  if grep -q duckdns "$f"; then
    cp -L "$f" /root/nginx-backup/ && rm "$f"
    echo "   removido de sites-enabled: $f (backup em /root/nginx-backup)"
  fi
done

echo "==> 3/6 Instalando config nova"
mkdir -p /var/www/certbot
if [ -f "$CERT_DIR/fullchain.pem" ]; then
  install -m 0644 "$CONF_SRC" "$SITE"
else
  # Sem certificado ainda: sobe sem o bloco 443 (último bloco do arquivo).
  sed '/^# --- Público HTTPS ---/,$d' "$CONF_SRC" > "$SITE"
fi
ln -sf "$SITE" /etc/nginx/sites-enabled/justdoit
nginx -t && systemctl reload nginx

echo "==> 4/6 Emitindo certificado para $IP"
if [ ! -f "$CERT_DIR/fullchain.pem" ]; then
  certbot certonly --non-interactive --agree-tos --register-unsafely-without-email \
    --preferred-profile shortlived \
    --webroot --webroot-path /var/www/certbot \
    --ip-address "$IP" \
    --deploy-hook "systemctl reload nginx"
fi

echo "==> 5/6 Ativando HTTPS"
install -m 0644 "$CONF_SRC" "$SITE"
[ -f /etc/letsencrypt/options-ssl-nginx.conf ] || sed -i '/options-ssl-nginx.conf/d' "$SITE"
[ -f /etc/letsencrypt/ssl-dhparams.pem ]      || sed -i '/ssl-dhparams.pem/d' "$SITE"
nginx -t && systemctl reload nginx

echo "==> 6/6 CORS em $ENV_FILE"
set_env() {
  if grep -q "^$1=" "$ENV_FILE"; then sed -i "s|^$1=.*|$1=$2|" "$ENV_FILE"; else echo "$1=$2" >> "$ENV_FILE"; fi
}
cp "$ENV_FILE" "$ENV_FILE.bak.$(date +%s)"
set_env CORS_ALLOWED_ORIGINS https://sonallycecilia.github.io
set_env PUBLIC_TASK_API_URL "https://$IP/justdoit"
for s in auth task schedule notification; do systemctl restart "justdoit-$s.service"; done

echo
echo "Pronto. Aguardando os serviços subirem..."
code=000
for _ in $(seq 1 24); do
  sleep 5
  code=$(curl -s -o /dev/null -w '%{http_code}' "https://$IP/justdoit/auth/me" || true)
  [ "$code" = 401 ] && break
done
echo "Teste https://$IP/justdoit/auth/me -> $code (esperado: 401)"
[ "$code" = 401 ]
