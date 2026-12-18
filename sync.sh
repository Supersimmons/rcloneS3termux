#!/bin/sh
#
# Upload Android camera media to an rclone remote (Cubbit / any S3), organized by year/month.
#
# Usage: sync.sh [-n] [-h]
#   -n   dry-run: show what would be uploaded, upload nothing
#   -h   show this help
#
# Every setting can be overridden by environment variables or by a config file
# (default: ~/.config/rclone-s3-uploader.conf, plain "KEY=value" lines).

set -eu

# ---------------------------------------------------------------------------
# ⚙️ Settings (defaults)
# ---------------------------------------------------------------------------
CONFIG="${CONFIG:-$HOME/.config/rclone-s3-uploader.conf}"
# shellcheck disable=SC1090
[ -f "$CONFIG" ] && . "$CONFIG"

SRC="${SRC:-$HOME/storage/dcim/Camera}"          # 📁 folder to scan
DEST="${DEST:-s3remote:your-bucket/folder}"      # 🗂 remote base folder
LOG_FILE="${LOG_FILE:-$HOME/storage/shared/upload_log.txt}"  # 🧾 history (appended)
DRYRUN="${DRYRUN:-0}"                            # 1 = simulate
WIFI_ONLY="${WIFI_ONLY:-0}"                      # 1 = run only on Wi-Fi (needs Termux:API)
COMPARE="${COMPARE:---checksum}"                 # or --size-only (faster, fewer reads)
RCLONE_EXTRA="${RCLONE_EXTRA:-}"                 # extra rclone flags, e.g. "--transfers=2"

while getopts "nh" opt; do
    case "$opt" in
        n) DRYRUN=1 ;;
        h) sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) exit 2 ;;
    esac
done

DEST="${DEST%/}"   # avoid "folder//2025" paths

# ---------------------------------------------------------------------------
# 🔒 Pre-flight checks
# ---------------------------------------------------------------------------
die() { echo "❌ $*" >&2; exit 1; }

command -v rclone >/dev/null 2>&1 || die "rclone not found (pkg install rclone)"
[ -d "$SRC" ] || die "Source folder not found: $SRC (did you run termux-setup-storage?)"
rclone listremotes | grep -qx "${DEST%%:*}:" || die "rclone remote '${DEST%%:*}:' is not configured (rclone config)"

if [ "$WIFI_ONLY" -eq 1 ]; then
    command -v termux-wifi-connectioninfo >/dev/null 2>&1 \
        || die "WIFI_ONLY=1 needs Termux:API (pkg install termux-api)"
    termux-wifi-connectioninfo | grep -q '"supplicant_state": "COMPLETED"' \
        || { echo "📵 Not on Wi-Fi, skipping."; exit 0; }
fi

# Prevent two runs at the same time (e.g. scheduler + manual run)
lock="${TMPDIR:-/tmp}/rclone-s3-uploader.lock"
mkdir "$lock" 2>/dev/null || die "Another upload is already running ($lock)"
work=$(mktemp -d)
trap 'rm -rf "$work"; rmdir "$lock" 2>/dev/null; command -v termux-wake-unlock >/dev/null 2>&1 && termux-wake-unlock' EXIT INT TERM

# Keep the CPU awake during long uploads, if available
command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true

# ---------------------------------------------------------------------------
# 📅 Group files by year/month of modification time (one list per month)
# ---------------------------------------------------------------------------
echo "🔍 Scanning $SRC ..."
find "$SRC" -type f ! -name '.trashed-*' ! -name '.pending-*' | while IFS= read -r file; do
    ym=$(date -r "$file" +%Y-%m)
    printf '%s\n' "${file#"$SRC"/}" >> "$work/$ym.lst"
done

scanned=$(cat "$work"/*.lst 2>/dev/null | wc -l | tr -d ' ')
[ "$scanned" -gt 0 ] || { echo "ℹ️ No files found."; exit 0; }

# ---------------------------------------------------------------------------
# ⬆️ One rclone call per month: rclone itself skips files already uploaded
# ---------------------------------------------------------------------------
[ "$DRYRUN" -eq 1 ] && dry="--dry-run" || dry=""
failed=0
{ echo "📃 Run start: $(date) ${dry:+(dry-run)}"; } >> "$LOG_FILE"

for list in "$work"/*.lst; do
    ym=$(basename "$list" .lst)
    target="$DEST/${ym%-*}/${ym#*-}"
    echo "📂 ${ym%-*}/${ym#*-}: $(wc -l < "$list" | tr -d ' ') file(s) → $target/"
    # shellcheck disable=SC2086
    rclone copy "$SRC" "$target" \
        --files-from-raw "$list" --no-traverse \
        $COMPARE $dry $RCLONE_EXTRA \
        --log-level INFO --log-file "$work/rclone.log" \
        || failed=$((failed+1))
done

# rclone logs one line per copied (or, in dry-run, skipped) file
uploaded=$(grep -cE ': (Copied|Skipped copy)' "$work/rclone.log" || true)
grep -E ': (Copied|Skipped copy)|ERROR' "$work/rclone.log" >> "$LOG_FILE" || true
echo "📌 Run end: $(date) — uploaded: $uploaded, scanned: $scanned, failed months: $failed" >> "$LOG_FILE"

if [ "$DRYRUN" -eq 1 ]; then
    echo "🧪 Dry-run: $uploaded file(s) would be uploaded to $DEST/ (scanned: $scanned)"
else
    echo "✅ Done: $uploaded file(s) uploaded to $DEST/ (scanned: $scanned)"
fi
[ "$failed" -eq 0 ] || die "$failed month(s) had errors, see $LOG_FILE"
