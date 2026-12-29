#!/bin/bash
# Safe isolated updater for a single Ciro bot directory from itsimyasi/Ciro (master)
# Does NOT touch /root/install.sh, /usr/local/bin/Ciro, or any second bot on the same VPS.
# Usage:
#   bash <(curl -Ls https://raw.githubusercontent.com/itsimyasi/Ciro/master/update_royalv.sh) /path/to/bot/dir
set -euo pipefail

REPO="itsimyasi/Ciro"
BRANCH="master"
TARGET_DIR="${1:-}"

# Auto-detect RoyalV bot directory by domain in config.php if no path was passed
if [ -z "$TARGET_DIR" ]; then
  for cand in /var/www/html/*/config.php /var/www/*/config.php /home/*/public_html/config.php; do
    [ -f "$cand" ] || continue
    if grep -qi "bot\.royalv\.shop" "$cand" 2>/dev/null; then
      TARGET_DIR="$(dirname "$cand")"
      break
    fi
  done
fi

if [ -z "$TARGET_DIR" ] || [ ! -f "$TARGET_DIR/config.php" ]; then
  echo "ERROR: Could not find target bot directory with config.php."
  echo "Pass the exact directory explicitly, e.g.:"
  echo "  bash <(curl -Ls https://raw.githubusercontent.com/${REPO}/${BRANCH}/update_royalv.sh) /var/www/html/royalv"
  exit 1
fi

echo "==> Target bot directory: $TARGET_DIR"
echo "==> Source repository:    https://github.com/${REPO} (${BRANCH})"

STAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="/root/royalv-backups"
mkdir -p "$BACKUP_DIR"
BACKUP_FILE="${BACKUP_DIR}/pre-update_${STAMP}.tar.gz"

echo "==> Creating backup: $BACKUP_FILE"
tar --exclude='vendor' --exclude='*.log' -czf "$BACKUP_FILE" -C "$(dirname "$TARGET_DIR")" "$(basename "$TARGET_DIR")"

TMP_DIR="$(mktemp -d /tmp/royalv_upd_XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "==> Downloading latest package from ${REPO}..."
curl -fsSL --max-time 60 -o "$TMP_DIR/src.zip" "https://github.com/${REPO}/archive/refs/heads/${BRANCH}.zip"
unzip -q "$TMP_DIR/src.zip" -d "$TMP_DIR"
SRC_DIR="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d | head -n 1)"

if [ -z "$SRC_DIR" ] || [ ! -f "$SRC_DIR/admin.php" ] || [ ! -f "$SRC_DIR/version" ]; then
  echo "ERROR: Downloaded archive looks invalid. Aborting (nothing changed)."
  exit 1
fi

echo "==> Syncing files (preserving config.php, vendor, storage, bot_logo.jpg, .htaccess)..."
rsync -a \
  --exclude='config.php' \
  --exclude='vendor/' \
  --exclude='storage/' \
  --exclude='backups/' \
  --exclude='.htaccess' \
  --exclude='app/assets/bot_logo.jpg' \
  --exclude='.git/' \
  --exclude='*.log' \
  "$SRC_DIR/" "$TARGET_DIR/"

# Preserve ownership
WEB_OWNER="$(stat -c '%U:%G' "$TARGET_DIR/config.php" 2>/dev/null || echo 'www-data:www-data')"
chown -R "$WEB_OWNER" "$TARGET_DIR" 2>/dev/null || true

# Run additive schema migration (table.php) safely
if [ -f "$TARGET_DIR/table.php" ] && command -v php >/dev/null 2>&1; then
  echo "==> Running database schema migration (table.php)..."
  (cd "$TARGET_DIR" && php table.php >/dev/null 2>&1 || true)
fi

NEW_VER="$(cat "$TARGET_DIR/version" 2>/dev/null || echo 'unknown')"
echo "✅ Done! Updated $TARGET_DIR to version ${NEW_VER} (backup: $BACKUP_FILE)"
echo "   Other bots and /root/install.sh on this server were NOT modified."
