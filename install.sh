#!/usr/bin/env bash
# Xzy VPS Bot - FULL auto installer
#   Order:  Menu -> Keys poochna -> apt update -> Docker/LXC uninstall -> fresh install -> service
#   Usage:  cd xzy-main && sudo bash install.sh
set -e
trap 'echo; echo "❌ ERROR: line $LINENO me fail hua. Upar ka error padho ya mujhe bhejo."' ERR

[ "$EUID" -eq 0 ] || { echo "Root se chalao:  sudo bash install.sh"; exit 1; }

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE="xzy-bot"
ENV_FILE="/etc/${SERVICE}.env"
TTY="${XZY_TTY:-/dev/tty}"          # keyboard se hamesha input lo
export DEBIAN_FRONTEND=noninteractive
export PATH="$PATH:/snap/bin"

[ -f "$APP_DIR/xzy.py" ] || { echo "xzy.py nahi mila. Script ko xzy-main folder me rakho."; exit 1; }

# ── input helpers (visible input, taaki paste dikhe) ──
ask_required() {  # $1=var $2=prompt $3=numeric(0/1)
  local val=""
  while [ -z "$val" ]; do
    printf '%s: ' "$2" >&2
    IFS= read -r val < "$TTY" || true
    val="$(printf '%s' "$val" | tr -d '[:space:]')"
    if [ -z "$val" ]; then echo "   ! Ye ZAROORI hai, khali nahi chhod sakte." >&2; continue; fi
    if [ "$3" = "1" ] && ! [[ "$val" =~ ^[0-9]+$ ]]; then
      echo "   ! Sirf number hona chahiye (Discord User ID)." >&2; val=""
    fi
  done
  printf -v "$1" '%s' "$val"
}
ask_optional() {  # $1=var $2=prompt
  local val=""
  printf '%s (optional - skip karne ke liye Enter): ' "$2" >&2
  IFS= read -r val < "$TTY" || true
  printf -v "$1" '%s' "$(printf '%s' "$val" | tr -d '[:space:]')"
}
ask_line() {      # $1=var $2=prompt
  local val=""
  printf '%s' "$2" >&2
  IFS= read -r val < "$TTY" || true
  printf -v "$1" '%s' "$val"
}

# ═══════════════════ 0. MENU ═══════════════════
echo "======================================"
echo "        XZY VPS BOT - AUTO INSTALL"
echo "======================================"
echo "Kaunsa runtime install karna hai?"
echo "  1) Docker"
echo "  2) LXC"
echo "  3) Dono (Docker + LXC)"
CHOICE=""
while [[ ! "$CHOICE" =~ ^[123]$ ]]; do ask_line CHOICE "Option (1/2/3): "; done
WANT_DOCKER=0; WANT_LXC=0
if [ "$CHOICE" = "1" ] || [ "$CHOICE" = "3" ]; then WANT_DOCKER=1; fi
if [ "$CHOICE" = "2" ] || [ "$CHOICE" = "3" ]; then WANT_LXC=1; fi

# ═══════════════════ 1. KEYS (install se pehle) ═══════════════════
echo
echo "---------- BOT SETTINGS ----------"
USE_OLD="n"
if [ -f "$ENV_FILE" ]; then
  ask_line r "Purani keys mili ($ENV_FILE). Wahi use karni hain? (y/N): "
  if [ "$r" = "y" ] || [ "$r" = "Y" ]; then USE_OLD="y"; fi
fi
if [ "$USE_OLD" != "y" ]; then
  echo
  echo "ZAROORI (dono dene padenge):"
  ask_required ADMIN_ID "  1) Admin ID (apna Discord User ID)" 1
  ask_required DT       "  2) Discord Bot Token" 0
  echo
  echo "OPTIONAL (bina diye Enter dabao):"
  ask_optional TS "  3) Tailscale Auth Key"
  ask_optional OR "  4) OpenRouter API Key"
  {
    echo "MAIN_ADMIN_ID=$ADMIN_ID"
    echo "DISCORD_TOKEN=$DT"
    echo "TAILSCALE_AUTH_KEY=$TS"
    echo "OPENROUTER_API_KEY=$OR"
    if [ "$WANT_LXC" = "1" ]; then echo "LXC_BIN=/snap/bin/lxc"; fi
  } > "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  echo "   ✔ Settings save ho gayi."
fi
# LXC_BIN env me sahi rakho (purani file reuse ho to bhi)
sed -i '/^LXC_BIN=/d' "$ENV_FILE"
if [ "$WANT_LXC" = "1" ]; then echo "LXC_BIN=/snap/bin/lxc" >> "$ENV_FILE"; fi

# ═══════════════════ 2. SYSTEM UPDATE ═══════════════════
echo; echo "==> [1/5] System update (apt update + upgrade)..."
apt-get update -y
apt-get upgrade -y || true
apt-get install -y python3 python3-pip python3-venv git curl ca-certificates snapd iptables

# ═══════════════════ 3. UNINSTALL Docker + LXC ═══════════════════
echo; echo "==> [2/5] Purana Docker aur LXC uninstall..."
OLD_D=""; OLD_L=""
if command -v docker >/dev/null 2>&1; then OLD_D="$(docker ps -a --format '{{.Names}}' 2>/dev/null || true)"; fi
if command -v lxc    >/dev/null 2>&1; then OLD_L="$(lxc list -c n --format csv 2>/dev/null || true)"; fi
if [ -n "$OLD_D$OLD_L" ]; then
  echo "    WARNING: Ye containers DELETE ho jayenge:"
  for n in $OLD_D; do echo "      [docker] $n"; done
  for n in $OLD_L; do echo "      [lxc]    $n"; done
  ask_line c "    Continue? ('yes' likho): "
  [ "$c" = "yes" ] || { echo "Cancel kiya."; exit 1; }
fi
if command -v docker >/dev/null 2>&1; then
  docker ps -aq 2>/dev/null | xargs -r docker rm -f >/dev/null 2>&1 || true
fi
systemctl stop docker docker.socket containerd >/dev/null 2>&1 || true
apt-get purge -y docker.io docker-ce docker-ce-cli docker-compose-plugin docker-buildx-plugin \
  docker-ce-rootless-extras containerd containerd.io runc podman-docker >/dev/null 2>&1 || true
snap remove --purge docker >/dev/null 2>&1 || true
rm -rf /var/lib/docker /var/lib/containerd /etc/docker
for n in $OLD_L; do lxc delete "$n" --force >/dev/null 2>&1 || true; done
snap remove --purge lxd   >/dev/null 2>&1 || true
snap remove --purge incus >/dev/null 2>&1 || true
apt-get purge -y lxd lxd-client lxd-installer lxc lxc-utils lxcfs liblxc1 >/dev/null 2>&1 || true
rm -rf /var/lib/lxd /var/lib/lxc /var/snap/lxd /etc/lxc
apt-get autoremove -y >/dev/null 2>&1 || true
echo "    Docker + LXC clean."

# ═══════════════════ 4. FRESH INSTALL ═══════════════════
echo; echo "==> [3/5] Fresh install..."
if [ "$WANT_DOCKER" = "1" ]; then
  echo "    -> Docker install ho raha hai..."
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
  if docker run --rm hello-world >/dev/null 2>&1; then echo "    Docker test OK"; else echo "    (Docker test fail)"; fi
fi
if [ "$WANT_LXC" = "1" ]; then
  echo "    -> LXC (LXD) install ho raha hai..."
  systemctl enable --now snapd.socket >/dev/null 2>&1 || true
  ln -sf /var/lib/snapd/snap /snap 2>/dev/null || true
  snap wait system seed.loaded >/dev/null 2>&1 || true
  snap install lxd
  lxd waitready
  lxd init --auto
  iptables -P FORWARD ACCEPT 2>/dev/null || true
  if lxc launch images:ubuntu/22.04 xzy-test >/dev/null 2>&1; then
    lxc delete xzy-test --force; echo "    LXC test OK"
  else
    echo "    (LXC test fail - internet/images check karo)"
  fi
fi

# ═══════════════════ 5. PYTHON ═══════════════════
echo; echo "==> [4/5] Python venv + dependencies..."
python3 -m venv "$APP_DIR/venv"
"$APP_DIR/venv/bin/pip" install --upgrade pip
if [ -f "$APP_DIR/requirements.txt" ]; then
  "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt"
else
  "$APP_DIR/venv/bin/pip" install "discord.py>=2.3"
fi
if grep -qE '^MAIN_ADMIN_ID = [0-9]+' "$APP_DIR/xzy.py"; then
  cp "$APP_DIR/xzy.py" "$APP_DIR/xzy.py.bak"
  sed -i -E 's/^MAIN_ADMIN_ID = [0-9]+/MAIN_ADMIN_ID = int(os.getenv("MAIN_ADMIN_ID", "0"))/' "$APP_DIR/xzy.py"
  echo "    xzy.py patched: Admin ID ab env se aayega (backup: xzy.py.bak)"
fi

# ═══════════════════ 6. SERVICE ═══════════════════
echo; echo "==> [5/5] Background service ban rahi hai..."
cat > "/etc/systemd/system/${SERVICE}.service" <<EOF
[Unit]
Description=Xzy VPS Discord Bot
After=network-online.target snap.lxd.daemon.service docker.service
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$APP_DIR
EnvironmentFile=$ENV_FILE
Environment=PATH=/snap/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=$APP_DIR/venv/bin/python $APP_DIR/xzy.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable "$SERVICE" >/dev/null 2>&1
systemctl restart "$SERVICE"

echo
echo "✅ Done! Bot background me chal raha hai (reboot ke baad bhi auto-start)."
echo "  Status : systemctl status $SERVICE"
echo "  Logs   : journalctl -u $SERVICE -f"
echo "  Restart: systemctl restart $SERVICE"
echo "  Keys   : nano $ENV_FILE   (phir restart)"
