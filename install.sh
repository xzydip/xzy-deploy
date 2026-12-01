#!/usr/bin/env bash
# Xzy VPS Bot - FULL auto installer
#   1) Menu: 1 = Docker, 2 = LXC (3 = Dono)
#   2) apt update/upgrade + Docker & LXC dono purane uninstall
#   3) Chuna hua runtime fresh install
#   4) Admin ID + Discord Token (zaroori), baaki keys optional
#   5) systemd service (background + reboot ke baad auto-start)
#
# Usage:  cd xzy-main && sudo bash install.sh
set -e

[ "$EUID" -eq 0 ] || { echo "Root se chalao:  sudo bash install.sh"; exit 1; }

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE="xzy-bot"
ENV_FILE="/etc/${SERVICE}.env"
export DEBIAN_FRONTEND=noninteractive
export PATH="$PATH:/snap/bin"

[ -f "$APP_DIR/xzy.py" ] || { echo "xzy.py nahi mila. Script ko xzy-main folder me rakho."; exit 1; }

ask_required() {  # $1=var $2=prompt $3=secret(0/1) $4=numeric(0/1)
  local val=""
  while [ -z "$val" ]; do
    if [ "$3" = "1" ]; then read -rsp "$2: " val; echo; else read -rp "$2: " val; fi
    val="$(echo "$val" | tr -d '[:space:]')"
    if [ -z "$val" ]; then echo "   ! Ye zaroori hai, khali nahi chhod sakte."; continue; fi
    if [ "$4" = "1" ] && ! [[ "$val" =~ ^[0-9]+$ ]]; then
      echo "   ! Sirf number hona chahiye (Discord User ID)."; val=""
    fi
  done
  printf -v "$1" '%s' "$val"
}
ask_optional() {  # $1=var $2=prompt
  local val=""
  read -rsp "$2 (optional, skip = Enter): " val; echo
  printf -v "$1" '%s' "$(echo "$val" | tr -d '[:space:]')"
}

# ───────────────────────── 0. Menu ─────────────────────────────────
echo "======================================"
echo "        XZY VPS BOT - AUTO INSTALL"
echo "======================================"
echo "Kaunsa runtime install karna hai?"
echo "  1) Docker"
echo "  2) LXC"
echo "  3) Dono (Docker + LXC)"
CHOICE=""
while [[ ! "$CHOICE" =~ ^[123]$ ]]; do read -rp "Option (1/2/3): " CHOICE; done
WANT_DOCKER=0; WANT_LXC=0
[ "$CHOICE" = "1" ] || [ "$CHOICE" = "3" ] && WANT_DOCKER=1 || true
[ "$CHOICE" = "2" ] || [ "$CHOICE" = "3" ] && WANT_LXC=1 || true

# ───────────────────────── 1. System update ────────────────────────
echo; echo "==> [1/6] System update (apt update + upgrade)..."
apt-get update -y
apt-get upgrade -y
apt-get install -y python3 python3-pip python3-venv git curl ca-certificates snapd iptables

# ───────────────────────── 2. Docker + LXC uninstall ───────────────
echo; echo "==> [2/6] Purana Docker aur LXC uninstall..."
OLD_D=""; OLD_L=""
command -v docker >/dev/null 2>&1 && OLD_D="$(docker ps -a --format '{{.Names}}' 2>/dev/null || true)"
command -v lxc    >/dev/null 2>&1 && OLD_L="$(lxc list -c n --format csv 2>/dev/null || true)"
if [ -n "$OLD_D$OLD_L" ]; then
  echo "    WARNING: Ye containers DELETE ho jayenge:"
  [ -n "$OLD_D" ] && echo "$OLD_D" | sed 's/^/      [docker] /'
  [ -n "$OLD_L" ] && echo "$OLD_L" | sed 's/^/      [lxc]    /'
  read -rp "    Continue? (yes likho): " c
  [ "$c" = "yes" ] || { echo "Cancel kiya."; exit 1; }
fi
# Docker hatao
if command -v docker >/dev/null 2>&1; then
  docker ps -aq 2>/dev/null | xargs -r docker rm -f >/dev/null 2>&1 || true
fi
systemctl stop docker docker.socket containerd >/dev/null 2>&1 || true
apt-get purge -y docker.io docker-ce docker-ce-cli docker-compose-plugin docker-buildx-plugin \
  docker-ce-rootless-extras containerd containerd.io runc podman-docker >/dev/null 2>&1 || true
snap remove --purge docker >/dev/null 2>&1 || true
rm -rf /var/lib/docker /var/lib/containerd /etc/docker
# LXC hatao
for n in $OLD_L; do lxc delete "$n" --force >/dev/null 2>&1 || true; done
snap remove --purge lxd   >/dev/null 2>&1 || true
snap remove --purge incus >/dev/null 2>&1 || true
apt-get purge -y lxd lxd-client lxd-installer lxc lxc-utils lxcfs liblxc1 >/dev/null 2>&1 || true
rm -rf /var/lib/lxd /var/lib/lxc /var/snap/lxd /etc/lxc
apt-get autoremove -y >/dev/null 2>&1 || true
echo "    Docker + LXC clean."

# ───────────────────────── 3. Fresh install ────────────────────────
echo; echo "==> [3/6] Fresh install..."
if [ "$WANT_DOCKER" = "1" ]; then
  echo "    -> Docker install ho raha hai..."
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
  docker run --rm hello-world >/dev/null 2>&1 && echo "    Docker test OK" || echo "    (Docker test fail - baad me check karo)"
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
    echo "    (LXC test launch fail - internet/images check karo)"
  fi
fi

# ───────────────────────── 4. Python deps ──────────────────────────
echo; echo "==> [4/6] Python venv + dependencies..."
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

# ───────────────────────── 5. Keys ─────────────────────────────────
echo; echo "==> [5/6] Bot ki settings"
REUSE="n"
if [ -f "$ENV_FILE" ]; then
  read -rp "    Purani keys mili. Wahi use karein? (Y/n): " r
  if [ "$r" = "n" ] || [ "$r" = "N" ]; then REUSE="n"; else REUSE="y"; fi
fi
if [ "$REUSE" != "y" ]; then
  echo; echo "  --- ZAROORI ---"
  ask_required ADMIN_ID "  Admin ID (Discord User ID)" 0 1
  ask_required DT "  Discord Bot Token (paste karo, screen pe nahi dikhega)" 1 0
  echo; echo "  --- OPTIONAL (Enter dabake skip karo) ---"
  ask_optional TS "  Tailscale Auth Key"
  ask_optional OR "  OpenRouter API Key"
  {
    echo "MAIN_ADMIN_ID=$ADMIN_ID"
    echo "DISCORD_TOKEN=$DT"
    echo "TAILSCALE_AUTH_KEY=$TS"
    echo "OPENROUTER_API_KEY=$OR"
    [ "$WANT_LXC" = "1" ] && echo "LXC_BIN=/snap/bin/lxc"
  } > "$ENV_FILE"
  chmod 600 "$ENV_FILE"
fi

# ───────────────────────── 6. systemd ──────────────────────────────
echo; echo "==> [6/6] Background service ban rahi hai..."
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
