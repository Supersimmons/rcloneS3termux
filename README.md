# 📤 Android Auto Uploader to S3-Compatible Storage (Termux + rclone)

Uploads the photos and videos in your Android Camera folder to an S3-compatible
storage (Cubbit, Wasabi, Backblaze B2, MinIO…) or any other rclone backend,
organized in `year/month` folders. Runs in [Termux](https://termux.dev) with plain `sh`.

## 🔧 Features

- ♻️ **Incremental**: files already on the remote are skipped (rclone compares checksums, nothing is downloaded)
- 📅 Organizes files by modification date (`2025/04/`, `2025/05/`…)
- ⚡ One rclone call per month instead of one per file: much faster on large galleries
- 🧪 Dry-run mode (`-n`)
- 🧾 Appends a history of every run to a log file
- 📶 Optional Wi-Fi-only mode, lock against concurrent runs, wake-lock during upload
- ⚙️ Configurable via config file or environment variables: no need to edit the script

## 🚀 Setup

```sh
pkg install rclone            # termux-api too, for WIFI_ONLY / wake-lock
termux-setup-storage          # grant access to /sdcard
rclone config                 # create a remote, e.g. "s3remote" (type s3, provider Other/Cubbit…)
curl -LO https://raw.githubusercontent.com/Supersimmons/rcloneS3termux/main/sync.sh
chmod +x sync.sh
```

Create `~/.config/rclone-s3-uploader.conf`:

```sh
DEST="s3remote:your-bucket/folder"
# SRC="$HOME/storage/dcim/Camera"
# LOG_FILE="$HOME/storage/shared/upload_log.txt"
# WIFI_ONLY=1
# COMPARE="--size-only"        # faster: skips reading local files for checksums
# RCLONE_EXTRA="--transfers=2 --bwlimit=2M"
```

Any of these can also be passed as environment variables, e.g. `DEST=other:bucket ./sync.sh`.

## ▶️ Usage

```sh
./sync.sh -n    # dry-run: show what would be uploaded
./sync.sh       # upload
./sync.sh -h    # help
```

Example output:

```
🔍 Scanning /data/data/com.termux/files/home/storage/dcim/Camera ...
📂 2025/04: 312 file(s) → s3remote:your-bucket/folder/2025/04/
📂 2025/05: 128 file(s) → s3remote:your-bucket/folder/2025/05/
✅ Done: 2 file(s) uploaded to s3remote:your-bucket/folder/ (scanned: 440)
```

Resulting layout:

```
s3remote:your-bucket/folder/
├── 2025/
│   ├── 04/
│   └── 05/
```

## ⏰ Run automatically

With Termux:API's job scheduler (every 6 hours, only on unmetered network, only while charging):

```sh
termux-job-scheduler --script ~/sync.sh --period-ms 21600000 \
  --network unmetered --charging true --persisted true
```

Or with cron: `pkg install cronie && crontab -e`, then add `0 */6 * * * $HOME/sync.sh` and start `crond`.

## ⚠️ Notes

- Folders are based on the file **modification date**; if you restore or copy files,
  that date may change.
- This only *copies*: files are never deleted on the phone or on the remote.

## 🤝 Contributing

Issues and pull requests are welcome.

## 📄 License

MIT
