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
USE_EXIF="${USE_EXIF:-1}"                        # 1 = read capture date from metadata (needs exiftool)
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
# 📅 Find the capture date of each file, in this order:
#    1. date in the file name   (IMG_20250426_141233.jpg, PXL_…, IMG-20250426-WA0001…)
#    2. EXIF / video metadata   (only if exiftool is installed: pkg install exiftool)
#    3. file modification time  (last resort: changes after a restore!)
# Result: $work/dated = "YYYY-MM|/full/path" lines
# ---------------------------------------------------------------------------
echo "🔍 Scanning $SRC ..."
find "$SRC" -type f ! -name '.trashed-*' ! -name '.pending-*' > "$work/all"
scanned=$(wc -l < "$work/all" | tr -d ' ')
[ "$scanned" -gt 0 ] || { echo "ℹ️ No files found."; exit 0; }

max_year=$(( $(date +%Y) + 1 ))
: > "$work/dated"; : > "$work/nodate"

# 1. File name (one awk pass for all files)
awk -v maxy="$max_year" -v dated="$work/dated" -v nodate="$work/nodate" '
{
    base = $0; sub(/.*\//, "", base)
    if (match(base, /(^|[^0-9])(19|20)[0-9][0-9][-_.]?[01][0-9][-_.]?[0-3][0-9]/)) {
        d = substr(base, RSTART, RLENGTH); gsub(/[^0-9]/, "", d); d = substr(d, length(d) - 7)
        y = substr(d, 1, 4) + 0; m = substr(d, 5, 2) + 0; dd = substr(d, 7, 2) + 0
        if (y >= 1990 && y <= maxy && m >= 1 && m <= 12 && dd >= 1 && dd <= 31) {
            printf "%04d-%02d|%s\n", y, m, $0 > dated; next
        }
    }
    print > nodate
}' "$work/all"
by_name=$(wc -l < "$work/dated" | tr -d ' ')

# 2. EXIF (one exiftool call for all remaining files)
by_exif=0
if [ "$USE_EXIF" -eq 1 ] && [ -s "$work/nodate" ] && command -v exiftool >/dev/null 2>&1; then
    echo "🏷  Reading metadata of $(wc -l < "$work/nodate" | tr -d ' ') file(s) without a date in the name..."
    exiftool -q -q -m -f -api QuickTimeUTC -charset filename=utf8 -d '%Y-%m' \
        -p '$DateTimeOriginal|$CreateDate|$Directory/$FileName' -@ "$work/nodate" \
        > "$work/exif" 2>/dev/null || true
    before=$(wc -l < "$work/dated")
    awk -v maxy="$max_year" -v dated="$work/dated" -v rest="$work/rest" '
    function ok(v) { return v ~ /^[12][0-9][0-9][0-9]-[01][0-9]$/ && substr(v,1,4)+0 >= 1990 && substr(v,1,4)+0 <= maxy }
    {
        a = index($0, "|"); dto = substr($0, 1, a - 1); r = substr($0, a + 1)
        b = index(r, "|");  cd = substr(r, 1, b - 1);   path = substr(r, b + 1)
        if (ok(dto))     print dto "|" path >> dated
        else if (ok(cd)) print cd  "|" path >> dated
        else             print path > rest
    }' "$work/exif"
    by_exif=$(( $(wc -l < "$work/dated") - before ))
    # files exiftool could not read at all also fall back to mtime
    sed 's/^[^|]*|[^|]*|//' "$work/exif" | LC_ALL=C sort > "$work/seen"
    LC_ALL=C sort "$work/nodate" | LC_ALL=C comm -23 - "$work/seen" >> "$work/rest"
    mv "$work/rest" "$work/nodate"
fi

# 3. Modification time
by_mtime=0
while IFS= read -r file; do
    printf '%s|%s\n' "$(date -r "$file" +%Y-%m)" "$file" >> "$work/dated"
    by_mtime=$((by_mtime+1))
done < "$work/nodate"

echo "📅 Dates: $by_name from file name, $by_exif from metadata, $by_mtime from modification time"
[ "$by_mtime" -eq 0 ] || [ "$USE_EXIF" -eq 0 ] || command -v exiftool >/dev/null 2>&1 \
    || echo "💡 Install exiftool (pkg install exiftool) to date those $by_mtime file(s) by their metadata"

# One list of relative paths per month
awk -v src="$SRC/" -v dir="$work" '{
    ym = substr($0, 1, 7); p = substr($0, 9)
    if (index(p, src) == 1) p = substr(p, length(src) + 1)
    print p > (dir "/" ym ".lst")
}' "$work/dated"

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
