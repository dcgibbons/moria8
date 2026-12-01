# Web Player Statistics (`play.moria8.org`)

Anonymous session and gameplay telemetry for the Commander X16 WebAssembly player (`webplay/index.html`), public aggregate dashboard (`webplay/stats.html`), and self-hosted collector (`tools/webplay_stats.py`).

## Privacy & Filtering Guarantees

- **Ephemeral session ID only:** Each browser tab generates a random per-tab UUID (`sessionId`). No cookies, no `localStorage` tracking ID, and no raw IP addresses are stored.
- **No player names:** `HALL.OF.FAME` entries and `"M8SV"` saves strip the 16-byte character name on the client before sending anything. Only a local 64-bit entry hash is sent for deduplication.
- **Opt-out toggle:** The footer `Stats: On / Stats: Off` button stores `moria8_stats_optout = "1"` in `localStorage` when disabled and immediately stops all network beacons.
- **Wizard-mode exclusion:** Saves with `GAME_FLAG_WIZARD` (`$02` in `zp_game_flags`) are recorded privately for maintainer diagnostics and excluded from all public aggregate totals and charts.
- **Import / Clear baseline protection:** Restored IndexedDB saves (`preRun`), imported `.zip`/save files, and cleared saves refresh local baselines so pre-existing files are never double-counted as new runs.

## Telemetry Events & Binary Offsets

Events are POSTed as compact JSON (`<= 4096 B`) to `/api/stats`:

| Event | Trigger | Payload |
| --- | --- | --- |
| `session_start` | WASM `postRun` | `session_id`, `version`, `device` (`desktop`/`mobile`), `active_sec`, `key_count`, `ui` flags |
| `session_heartbeat` | Every 60 s if `active_sec` grew | Same schema (SQLite merges monotonically via `MAX(...)`) |
| `session_end` | `pagehide` / `visibilitychange` hidden (`sendBeacon`) | Same schema |
| `run_finish` | New entry detected in `/saves/HALL.OF.FAME` | `race` (`0..7`), `class_id` (`0..5`), `level` (`1..40`), `max_dlvl` (`0..99`), `score`, `winner`, `entry_hash` |
| `save_snapshot` | Changed `THE.GAME`..`THE.GAME4` (`"M8SV"` V3) | `slot`, `race`, `class_id`, `level`, `dlvl`, `max_dlvl`, `gold`, `xp`, `turns`, `wizard`, `winner`, `digest` |

Verified binary offsets (cross-checked in `tools/webplay_stats.py --selftest`):

- **`HALL.OF.FAME`** (`core/6502/score_io.s`, `core/6502/score.s`): 4-byte header `M H 0x01 <count>`, followed by `<count> × 23`-byte records (`16..18`: 24-bit LE score, `19`: level, `20`: max depth, `21`: race, `22`: `class_id | (winner ? 0x80 : 0)`).
- **Save Schema V3** (`platforms/shared/save.s`, `core/6502/player.s`, `core/6502/zeropage.s`, `data/save_schema.json`): header `M8SV` + version `$23` at byte `7`; `player_data` at byte `8` (`+17` race, `+18` class, `+19` level, `+20` dlvl, `+43..45` gold, `+46..48` XP, `+56` max_dlvl); `ZP_STATE_START` at byte `282` (`+0..1` 16-bit LE turn counter, `+3` `zp_game_flags` where `$02` = wizard and `$04` = winner).

## Droplet Deployment (Ubuntu 24.04)

Create a dedicated system user and writable directories:

```bash
sudo useradd --system --no-create-home --shell /usr/sbin/nologin moria8-stats
sudo mkdir -p /var/lib/moria8-webplay-stats /var/www/play-stats
sudo chown -R moria8-stats:moria8-stats /var/lib/moria8-webplay-stats /var/www/play-stats
```

### systemd Unit (`/etc/systemd/system/moria8-webplay-stats.service`)

```ini
[Unit]
Description=Moria8 webplay anonymous stats collector (play.moria8.org)
After=network.target

[Service]
Type=simple
User=moria8-stats
Group=moria8-stats
WorkingDirectory=/opt/moria8
ExecStart=/usr/bin/python3 -B /opt/moria8/tools/webplay_stats.py serve \
  --host 127.0.0.1 \
  --port 8788 \
  --db /var/lib/moria8-webplay-stats/stats.db \
  --static-out /var/www/play-stats/stats.json \
  --publish-interval 30
Restart=always
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=/var/lib/moria8-webplay-stats /var/www/play-stats

[Install]
WantedBy=multi-user.target
```

Enable and start:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now moria8-webplay-stats
```

### nginx Configuration (`play.moria8.org`)

Keep `/var/www/play-stats/stats.json` outside `/var/www/play/` so `make webplay-publish` (`rsync -az --delete-after`) never deletes the live `stats.json` file:

```nginx
limit_req_zone $binary_remote_addr zone=webplay_stats:10m rate=30r/m;

server {
    listen 443 ssl http2;
    server_name play.moria8.org;
    root /var/www/play;

    # Public static stats summary generated atomically by moria8-webplay-stats
    location = /stats.json {
        alias /var/www/play-stats/stats.json;
        default_type application/json;
        add_header Cache-Control "public, max-age=30";
    }

    # Telemetry ingest endpoint
    location = /api/stats {
        limit_req zone=webplay_stats burst=20 nodelay;
        client_max_body_size 8k;
        proxy_pass http://127.0.0.1:8788/api/stats;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
    }

    location / {
        try_files $uri $uri/ =404;
    }
}
```

## Maintainer Private Report

Run from the droplet (or over Tailscale SSH) to inspect private device splits, session duration buckets, UI feature adoption, version counts, wizard-save filtering, and rejected payloads:

```bash
python3 /opt/moria8/tools/webplay_stats.py report --db /var/lib/moria8-webplay-stats/stats.db
```
