#!/bin/bash
# Startup script for Ubuntu 24.04 GCP Spot/On-Demand Moria8 remote workers.
# Reads configuration exclusively from GCE instance metadata attributes.
set -euo pipefail

exec >> /var/log/moria8-startup.log 2>&1
echo "=== moria8-startup begin $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="

meta() {
    local key="$1"
    local default="${2:-}"
    local val
    if val="$(curl -fsSL -H 'Metadata-Flavor: Google' \
        "http://metadata.google.internal/computeMetadata/v1/instance/attributes/${key}" 2>/dev/null)"; then
        printf '%s' "$val"
    else
        printf '%s' "$default"
    fi
}

BUCKET="$(meta moria8-bucket)"
IMAGE="$(meta moria8-image)"
CONTROLLER="$(meta moria8-controller)"
WORKERS="$(meta moria8-workers 60)"
PORTS="$(meta moria8-ports "")"
TMPFS_SIZE="$(meta moria8-tmpfs-size 48G)"
NODE_NAME="$(meta moria8-node "gcp-$(hostname)")"

if [ -z "$BUCKET" ] || [ -z "$IMAGE" ] || [ -z "$CONTROLLER" ]; then
    echo "error: required metadata missing (moria8-bucket, moria8-image, moria8-controller)" >&2
    exit 1
fi

echo "node=${NODE_NAME} workers=${WORKERS} tmpfs=${TMPFS_SIZE} ports=${PORTS:-all} image=${IMAGE}"

# Allow unprivileged user/net namespaces inside Docker on Ubuntu 24.04 so
# >20 concurrent VICE workers can isolate monitor ports via unshare.
cat > /etc/sysctl.d/99-moria8-userns.conf <<'EOF'
kernel.apparmor_restrict_unprivileged_userns = 0
EOF
sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 || true

# Install Docker if absent.
if ! command -v docker >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends docker.io curl ca-certificates
fi
systemctl enable --now docker

# Install Tailscale if absent.
if ! command -v tailscale >/dev/null 2>&1; then
    curl -fsSL https://tailscale.com/install.sh | sh
fi
systemctl enable --now tailscaled

# Mount tmpfs scratch dir to eliminate disk I/O contention across emulators.
mkdir -p /work
if ! mountpoint -q /work; then
    mount -t tmpfs -o "size=${TMPFS_SIZE},mode=0755" tmpfs /work
fi

# Fetch ROMs and secrets from private GCS bucket (intra-region download).
mkdir -p /roms /run/secrets
chmod 700 /run/secrets
gcloud storage rsync -r "gs://${BUCKET}/roms" /roms
gcloud storage cp "gs://${BUCKET}/secrets/worker.token" /run/secrets/worker.token
gcloud storage cp "gs://${BUCKET}/secrets/tailscale.key" /run/secrets/tailscale.key
chmod 600 /run/secrets/worker.token /run/secrets/tailscale.key

# Join tailnet with ephemeral auth key, then immediately remove the key from disk.
if ! tailscale status >/dev/null 2>&1; then
    tailscale up \
        --authkey="$(cat /run/secrets/tailscale.key)" \
        --hostname="${NODE_NAME}" \
        --accept-routes=false
fi
rm -f /run/secrets/tailscale.key
echo "tailscale ip: $(tailscale ip -4 2>/dev/null | head -n1 || echo unknown)"

# Authenticate Docker to Artifact Registry and pull worker image.
REGISTRY_HOST="${IMAGE%%/*}"
gcloud auth print-access-token | docker login -u oauth2accesstoken --password-stdin "https://${REGISTRY_HOST}"
docker pull "${IMAGE}"

# Verify unshare --user --map-root-user --net works inside the container.
if docker run --rm --entrypoint bash \
    --security-opt seccomp=unconfined \
    --security-opt apparmor=unconfined \
    "${IMAGE}" -c 'unshare --user --map-root-user --net true'; then
    echo "unshare netns check: PASS"
else
    echo "unshare netns check: FAIL" >&2
    if [ "${WORKERS}" -gt 20 ]; then
        echo "error: refusing to start ${WORKERS} workers without unshare netns support" >&2
        exit 1
    fi
fi

# Write systemd unit so GCE's 30s Spot preemption ACPI shutdown triggers graceful SIGTERM.
ports_arg=""
if [ -n "$PORTS" ]; then
    ports_arg=" --ports ${PORTS}"
fi

cat > /etc/systemd/system/moria8-worker.service <<EOF
[Unit]
Description=Moria8 remote playtest pull-worker (${NODE_NAME})
After=network-online.target docker.service tailscaled.service
Wants=network-online.target docker.service tailscaled.service

[Service]
Type=simple
Restart=always
RestartSec=10
TimeoutStopSec=25
ExecStartPre=-/usr/bin/docker rm -f moria8-worker
ExecStart=/usr/bin/docker run --rm --name moria8-worker --network=host --security-opt seccomp=unconfined --security-opt apparmor=unconfined -v /work:/work -v /roms:/roms:ro -v /run/secrets/worker.token:/run/secrets/worker.token:ro -e PLAYTEST_PLUS4_KERNAL=/roms/jiffydos/JiffyDOS_Plus4.bin -e PLAYTEST_KERNAL=/roms/jiffydos/JiffyDOS_C64.bin -e PLAYTEST_DOS1541=/roms/jiffydos/JiffyDOS_C1541.bin -e PLAYTEST_C128_KERNAL=/roms/jiffydos/JiffyDOS_C128.bin -e PLAYTEST_DOS1571=/roms/jiffydos/JiffyDOS_1571_repl310654.bin ${IMAGE} --controller ${CONTROLLER} --token-file /run/secrets/worker.token --node ${NODE_NAME} --workers ${WORKERS} --work-dir /work --nice 19 --shutdown-grace-s 20${ports_arg}
ExecStop=/usr/bin/docker stop -t 22 moria8-worker

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now moria8-worker.service
echo "=== moria8-startup complete $(date -u +%Y-%m-%dT%H:%M:%SZ) ==="
