#!/usr/bin/env bash
# Xzy VPS Bot - FULL auto installer
#  - purana LXC/LXD uninstall -> fresh LXC install (bot ke hisab se)
#  - Python venv + dependencies
#  - Admin ID + Discord Token (required), baaki keys optional (Enter = skip)
#  - systemd service (background + auto-start on reboot)
#
# Usage:  cd xzy-main && sudo bash install.sh
set -e

if [ "$EUID" -ne 0 ]; then
  echo "Root se chalao:  sudo bash install.sh"; exit 1
fi

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE="xzy-bot"
ENV_FILE="/etc/${SERVICE}.env"
export DEBIAN_FRONTEND=noninteractive

[ -f "$APP_DIR/xzy.py" ] || { echo "xzy.py nahi mila. Script ko xzy-main folder me rakho."; exit 1; }

ask_required() {  # $1=var  $2=prompt  $3=secret(0/1)  $4=numeric(0/1)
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
ask_optional() {  # $1=var  $2=prompt
  local val=""
  read -rsp "$2 (optional, skip = Enter): " val; echo
  printf -v "$1" '%s' "$(echo "$val" | tr -d '[:space:]')"
}

# ───────────────────────── 1. LXC uninstall ─────────────────────────
echo "==> [1/6] Purana LXC/LXD hataya ja raha hai..."
OLD=""
if command -v lxc >/dev/null 2>&1; then OLD="$(lxc list -c n --format csv 2>/dev/null || true)"; fi
if [ -n "$OLD" ]; then
  echo "    WARNING: In LXC containers ka data DELETE ho jayega:"
  echo "$OLD" | sed 's/^/      - /'
  read -rp "    Continue? (yes likho): " c
  [ "$c" = "yes" ] || { echo "Cancel kiya."; exit 1; }
  for n in $OLD; do lxc delete "$n" --force >/dev/null 2>&1 || true; done
fi
snap remove --purge lxd >/dev/null 2>&1 || true
snap remove --purge incus >/dev/null 2>&1 || true
apt-get purge -y lxd lxd-client lxd-installer lxc lxc-utils lxcfs liblxc1 >/dev/null 2>&1 || true
apt-get autoremove -y >/dev/null 2>&1 || true
rm -rf /var/lib/lxd /var/lib/lxc /var/snap/lxd /etc/lxc 2>/dev/null || true
echo "    Purana LXC clean."

# ───────────────────────── 2. Base packages ─────────────────────────
echo "==> [2/6] System packages..."
apt-get update -y
apt-get install -y python3 python3-pip python3-venv git curl snapd iptables bridge-utils

# ───────────────────────── 3. Fresh LXC ─────────────────────────────
echo "==> [3/6] Fresh LXC (LXD) install + bot ke liye setup..."
systemctl enable --now snapd.socket >/dev/null 2>&1 || true
ln -sf /var/lib/snapd/snap /snap 2>/dev/null || true
snap wait system seed.loaded >/dev/null 2>&1 || true
snap install lxd
export PATH="$PATH:/snap/bin"
lxd waitready
lxd init --auto                     # default: dir pool + lxdbr0 NAT bridge
# Docker ke saath iptables conflict avoid karne ke liye
iptables -P FORWARD ACCEPT 2>/dev/null || true
# Bot root se chalta hai -> usermod ki zarurat nahi
lxc launch images:ubuntu/22.04 xzy-test >/dev/null 2>&1 && lxc delete xzy-test --force && echo "    LXC test OK" \
  || echo "    (LXC test launch fail hua - internet/images check karo, baad me bhi chalega)"

read -rp "    Docker bhi install karna hai? (y/N): " d
if [ "$d" = "y" ] || [ "$d" = "Y" ]; then
  command -v docker >/dev/null 2>&1 || { curl -fsSL https://get.docker.com | sh; }
  systemctl enable --now docker
fi

# ───────────────────────── 4. Python deps ───────────────────────────
echo "==> [4/6] Python venv + dependencies..."
python3 -m venv "$APP_DIR/venv"
"$APP_DIR/venv/bin/pip" install --upgrade pip
if [ -f "$APP_DIR/requirements.txt" ]; then
  "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt"
else
  "$APP_DIR/venv/bin/pip" install "discord.py>=2.3"
fi

# Admin ID ko env se padhne ke liye xzy.py patch (ek hi baar)
if grep -qE '^MAIN_ADMIN_ID = [0-9]+' "$APP_DIR/xzy.py"; then
  cp "$APP_DIR/xzy.py" "$APP_DIR/xzy.py.bak"
  sed -i -E 's/^MAIN_ADMIN_ID = [0-9]+/MAIN_ADMIN_ID = int(os.getenv("MAIN_ADMIN_ID", "0"))/' "$APP_DIR/xzy.py"
  echo "    xzy.py patched: MAIN_ADMIN_ID ab env se aayega (backup: xzy.py.bak)"
fi

# ───────────────────────── 5. Keys ──────────────────────────────────
echo "==> [5/6] Bot ki settings"
REUSE="n"
if [ -f "$ENV_FILE" ]; then
  read -rp "    Purani keys ($ENV_FILE) mili. Wahi use karein? (Y/n): " REUSE
  [ "$REUSE" = "n" ] || [ "$REUSE" = "N" ] && REUSE="n" || REUSE="y"
fi
if [ "$REUSE" != "y" ]; then
  echo
  echo "  --- ZAROORI ---"
  ask_required ADMIN_ID "  Admin ID (Discord User ID)" 0 1
  ask_required DT       "  Discord Bot Token (paste karo, screen pe nahi dikhega)" 1 0
  echo
  echo "  --- OPTIONAL (Enter dabake skip karo) ---"
  ask_optional TS "  Tailscale Auth Key"
  ask_optional OR "  OpenRouter API Key"
  cat > "$ENV_FILE" <<EOF
MAIN_ADMIN_ID=$ADMIN_ID
DISCORD_TOKEN=$DT
TAILSCALE_AUTH_KEY=$TS
OPENROUTER_API_KEY=$OR
LXC_BIN=/snap/bin/lxc
EOF
  chmod 600 "$ENV_FILE"
fi

# ───────────────────────── 6. systemd ───────────────────────────────
echo "==> [6/6] Background service ban rahi hai..."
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
