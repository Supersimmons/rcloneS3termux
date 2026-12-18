# 📤 Upload automatico da Android verso storage S3 (Termux + rclone)

🇬🇧 [English version](README.md)

Carica le foto e i video della cartella Fotocamera del tuo Android su uno storage
compatibile S3 (Cubbit, Wasabi, Backblaze B2, MinIO…) o su qualsiasi altro backend
supportato da rclone, organizzati in cartelle `anno/mese`. Funziona in
[Termux](https://termux.dev) con il semplice `sh`.

## 🔧 Funzionalità

- ♻️ **Incrementale**: i file già presenti sul remote vengono saltati (rclone confronta i checksum, senza scaricare nulla)
- 📅 Organizza i file per **data di scatto** (`2025/04/`, `2025/05/`…), anche dopo il ripristino di un backup:
  data nel nome del file → metadati EXIF/video (con `exiftool`) → data di modifica come ultima risorsa
- ⚡ Una sola chiamata a rclone per mese invece di una per file: molto più veloce con gallerie grandi
- 🧪 Modalità di prova (`-n`)
- 🧾 Aggiunge lo storico di ogni esecuzione a un file di log
- 📶 Modalità solo Wi-Fi opzionale, blocco contro esecuzioni contemporanee, wake-lock durante l'upload
- ⚙️ Configurabile tramite file di configurazione o variabili d'ambiente: non serve modificare lo script

## 🚀 Installazione

```sh
pkg install rclone exiftool   # anche termux-api, per WIFI_ONLY / wake-lock
termux-setup-storage          # concede l'accesso a /sdcard
rclone config                 # crea un remote, es. "s3remote" (tipo s3, provider Other/Cubbit…)
curl -LO https://raw.githubusercontent.com/Supersimmons/rcloneS3termux/main/sync.sh
chmod +x sync.sh
```

Crea il file `~/.config/rclone-s3-uploader.conf`:

```sh
DEST="s3remote:tuo-bucket/cartella"
# SRC="$HOME/storage/dcim/Camera"
# LOG_FILE="$HOME/storage/shared/upload_log.txt"
# WIFI_ONLY=1
# USE_EXIF=0                   # non legge i metadati (più veloce, non serve exiftool)
# COMPARE="--size-only"        # più veloce: non rilegge i file locali per calcolare i checksum
# RCLONE_EXTRA="--transfers=2 --bwlimit=2M"
```

Ognuna di queste impostazioni si può passare anche come variabile d'ambiente, es. `DEST=altro:bucket ./sync.sh`.

## ▶️ Utilizzo

```sh
./sync.sh -n    # prova: mostra cosa verrebbe caricato
./sync.sh       # carica
./sync.sh -h    # aiuto
```

Esempio di output:

```
🔍 Scanning /data/data/com.termux/files/home/storage/dcim/Camera ...
📂 2025/04: 312 file(s) → s3remote:tuo-bucket/cartella/2025/04/
📂 2025/05: 128 file(s) → s3remote:tuo-bucket/cartella/2025/05/
✅ Done: 2 file(s) uploaded to s3remote:tuo-bucket/cartella/ (scanned: 440)
```

Struttura risultante:

```
s3remote:tuo-bucket/cartella/
├── 2025/
│   ├── 04/
│   └── 05/
```

## ✅ Verifica dell'upload

Per controllare che ogni file del telefono sia davvero sul remote, usa lo script compagno
[Rclone-Sync-Check](https://github.com/Supersimmons/Rclone-Sync-Check). Riconosce le cartelle
`AAAA/MM/` e legge lo stesso file di configurazione, quindi non c'è altro da impostare:

```sh
curl -LO https://raw.githubusercontent.com/Supersimmons/Rclone-Sync-Check/main/sync_check.sh
chmod +x sync_check.sh && ./sync_check.sh
```

Elenca i file mancanti sul remote o con dimensione diversa; rilanciando `sync.sh` vengono caricati.

## ⏰ Esecuzione automatica

Con il job scheduler di Termux:API (ogni 6 ore, solo su rete non a consumo, solo in carica):

```sh
termux-job-scheduler --script ~/sync.sh --period-ms 21600000 \
  --network unmetered --charging true --persisted true
```

Oppure con cron: `pkg install cronie && crontab -e`, aggiungi `0 */6 * * * $HOME/sync.sh` e avvia `crond`.

## ⚠️ Note

- La data di scatto viene presa prima dal nome del file (`IMG_20250426_141233.jpg`, `PXL_…`,
  `IMG-20250426-WA0001.jpg`, `Screenshot_2025-04-26-…`), poi dai metadati EXIF/video se
  `exiftool` è installato, e solo come ultima risorsa dalla data di modifica, che cambia
  quando i file vengono ripristinati o copiati. Il riepilogo di ogni esecuzione indica quanti file hanno usato ciascun metodo.
- Cambiare il modo in cui si calcolano le date non sposta i file già presenti sul remote: un file può
  essere caricato di nuovo nel mese corretto mentre la vecchia copia resta dov'era.
- Lo script *copia* soltanto: i file non vengono mai cancellati né dal telefono né dal remote.

## 🤝 Contribuire

Issue e pull request sono benvenute.

## 📄 Licenza

MIT
