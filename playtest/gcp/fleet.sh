#!/bin/bash
# Manage GCP Spot/On-Demand remote worker nodes for moria8 playtesting.
#
# Env vars (never hardcoded):
#   GCP_PROJECT       GCP project id (defaults to active gcloud config project)
#   GCP_REGION        GCP region (default: us-central1)
#   GCP_REPO          Artifact Registry Docker repo name (default: playtest)
#   GCP_BUCKET        Private GCS assets bucket (default: <project>-<number>-playtest-assets)
#   LOCAL_IMAGE       Local OCI image to push (default: localhost/moria8-worker:latest)
#   CONTAINER_CLI     podman or docker (auto-detected)
#   CONTROLLER_URL    Required for `launch`, e.g. http://<tailscale-ip>:8787
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
startup_script="${script_dir}/startup.sh"

GCP_PROJECT="${GCP_PROJECT:-$(gcloud config get-value project 2>/dev/null || true)}"
GCP_REGION="${GCP_REGION:-us-central1}"
GCP_REPO="${GCP_REPO:-playtest}"
LOCAL_IMAGE="${LOCAL_IMAGE:-localhost/moria8-worker:latest}"

if [ -z "$GCP_PROJECT" ]; then
    echo "error: set GCP_PROJECT or configure gcloud project" >&2
    exit 1
fi

CONTAINER_CLI="${CONTAINER_CLI:-}"
if [ -z "$CONTAINER_CLI" ]; then
    if command -v podman >/dev/null 2>&1; then
        CONTAINER_CLI="podman"
    else
        CONTAINER_CLI="docker"
    fi
fi

project_number() {
    gcloud projects describe "$GCP_PROJECT" --format='value(projectNumber)'
}

resolve_bucket() {
    if [ -n "${GCP_BUCKET:-}" ]; then
        printf '%s' "$GCP_BUCKET"
    else
        local num
        num="$(project_number)"
        printf '%s-%s-playtest-assets' "$GCP_PROJECT" "$num"
    fi
}

image_uri() {
    printf '%s-docker.pkg.dev/%s/%s/moria8-worker:latest' "$GCP_REGION" "$GCP_PROJECT" "$GCP_REPO"
}

cmd_setup() {
    local bucket num sa
    bucket="$(resolve_bucket)"
    num="$(project_number)"
    sa="${num}-compute@developer.gserviceaccount.com"

    if ! gcloud artifacts repositories describe "$GCP_REPO" \
        --location="$GCP_REGION" --project="$GCP_PROJECT" >/dev/null 2>&1; then
        gcloud artifacts repositories create "$GCP_REPO" \
            --repository-format=docker \
            --location="$GCP_REGION" \
            --project="$GCP_PROJECT" \
            --description="Moria8 remote playtest worker images"
    else
        echo "Artifact Registry repo already exists: ${GCP_REPO} (${GCP_REGION})"
    fi

    if ! gcloud storage buckets describe "gs://${bucket}" --project="$GCP_PROJECT" >/dev/null 2>&1; then
        gcloud storage buckets create "gs://${bucket}" \
            --project="$GCP_PROJECT" \
            --location="$GCP_REGION" \
            --uniform-bucket-level-access \
            --public-access-prevention
    else
        echo "GCS bucket already exists: gs://${bucket}"
    fi

    gcloud storage buckets add-iam-policy-binding "gs://${bucket}" \
        --member="serviceAccount:${sa}" \
        --role="roles/storage.objectViewer" \
        --project="$GCP_PROJECT" >/dev/null

    gcloud artifacts repositories add-iam-policy-binding "$GCP_REPO" \
        --location="$GCP_REGION" \
        --member="serviceAccount:${sa}" \
        --role="roles/artifactregistry.reader" \
        --project="$GCP_PROJECT" >/dev/null

    echo "Setup complete:"
    echo "  project : ${GCP_PROJECT}"
    echo "  repo    : ${GCP_REGION}-docker.pkg.dev/${GCP_PROJECT}/${GCP_REPO}"
    echo "  bucket  : gs://${bucket}"
    echo "  vm sa   : ${sa}"
}

cmd_push_image() {
    local registry dest
    registry="${GCP_REGION}-docker.pkg.dev"
    dest="$(image_uri)"

    gcloud auth print-access-token | "$CONTAINER_CLI" login \
        -u oauth2accesstoken --password-stdin "https://${registry}"
    "$CONTAINER_CLI" tag "$LOCAL_IMAGE" "$dest"
    "$CONTAINER_CLI" push "$dest"
    echo "Pushed ${dest}"
}

require_file() {
    local label="$1" path="$2"
    if [ -z "$path" ] || [ ! -f "$path" ]; then
        echo "error: ${label} file not found: ${path:-<unset>}" >&2
        exit 1
    fi
}

require_dir() {
    local label="$1" path="$2"
    if [ -z "$path" ] || [ ! -d "$path" ]; then
        echo "error: ${label} directory not found: ${path:-<unset>}" >&2
        exit 1
    fi
}

cmd_sync_assets() {
    local bucket
    bucket="$(resolve_bucket)"

    require_dir  "A2ROMS"                 "${A2ROMS:-}"
    require_dir  "ATARI8ROMS"             "${ATARI8ROMS:-}"
    require_dir  "BBCMROMS"               "${BBCMROMS:-}"
    require_file "X16ROM"                 "${X16ROM:-}"
    require_file "PLAYTEST_PLUS4_KERNAL"  "${PLAYTEST_PLUS4_KERNAL:-}"
    require_file "PLAYTEST_KERNAL"        "${PLAYTEST_KERNAL:-}"
    require_file "PLAYTEST_DOS1541"       "${PLAYTEST_DOS1541:-}"
    require_file "PLAYTEST_C128_KERNAL"   "${PLAYTEST_C128_KERNAL:-}"
    require_file "PLAYTEST_DOS1571"       "${PLAYTEST_DOS1571:-}"
    require_file "PLAYTEST_CPM_C128_DISK" "${PLAYTEST_CPM_C128_DISK:-}"
    require_file "WORKER_TOKEN_FILE"      "${WORKER_TOKEN_FILE:-}"
    require_file "TAILSCALE_KEY_FILE"     "${TAILSCALE_KEY_FILE:-}"

    gcloud storage rsync -r "$A2ROMS"     "gs://${bucket}/roms/apple2"
    gcloud storage rsync -r "$ATARI8ROMS" "gs://${bucket}/roms/atari8"
    gcloud storage rsync -r "$BBCMROMS"   "gs://${bucket}/roms/bbc"
    gcloud storage cp "$X16ROM"                 "gs://${bucket}/roms/x16/rom.bin"
    gcloud storage cp "$PLAYTEST_CPM_C128_DISK" "gs://${bucket}/roms/cpm-c128/cpm.system.622-580745.d64"

    gcloud storage cp "$PLAYTEST_PLUS4_KERNAL" "gs://${bucket}/roms/jiffydos/JiffyDOS_Plus4.bin"
    gcloud storage cp "$PLAYTEST_KERNAL"       "gs://${bucket}/roms/jiffydos/JiffyDOS_C64.bin"
    gcloud storage cp "$PLAYTEST_DOS1541"      "gs://${bucket}/roms/jiffydos/JiffyDOS_C1541.bin"
    gcloud storage cp "$PLAYTEST_C128_KERNAL"  "gs://${bucket}/roms/jiffydos/JiffyDOS_C128.bin"
    gcloud storage cp "$PLAYTEST_DOS1571"      "gs://${bucket}/roms/jiffydos/JiffyDOS_1571_repl310654.bin"

    gcloud storage cp "$WORKER_TOKEN_FILE"  "gs://${bucket}/secrets/worker.token"
    gcloud storage cp "$TAILSCALE_KEY_FILE" "gs://${bucket}/secrets/tailscale.key"

    echo "Synced objects in gs://${bucket}:"
    gcloud storage ls -r "gs://${bucket}/roms" "gs://${bucket}/secrets"
}

cmd_launch() {
    local count=1 machine="c3d-highcpu-60" workers=60 spot=1 ports=""
    local zones_csv="${GCP_REGION}-a,${GCP_REGION}-b,${GCP_REGION}-c,${GCP_REGION}-f"
    local prefix="moria8-spot" tmpfs="48G" disk_type="hyperdisk-balanced" disk_size="40GB"
    local start_index=1 max_run_duration=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --count)            count="$2"; shift 2 ;;
            --machine)          machine="$2"; shift 2 ;;
            --workers)          workers="$2"; shift 2 ;;
            --spot)             spot=1; shift ;;
            --on-demand)        spot=0; shift ;;
            --ports)            ports="$2"; shift 2 ;;
            --zones)            zones_csv="$2"; shift 2 ;;
            --prefix)           prefix="$2"; shift 2 ;;
            --tmpfs)            tmpfs="$2"; shift 2 ;;
            --disk-type)        disk_type="$2"; shift 2 ;;
            --disk-size)        disk_size="$2"; shift 2 ;;
            --start-index)      start_index="$2"; shift 2 ;;
            --max-run-duration) max_run_duration="$2"; shift 2 ;;
            *) echo "error: unknown launch arg: $1" >&2; exit 1 ;;
        esac
    done

    if [ -z "${CONTROLLER_URL:-}" ]; then
        echo "error: CONTROLLER_URL must be set for launch" >&2
        exit 1
    fi

    local bucket image
    bucket="$(resolve_bucket)"
    image="$(image_uri)"

    IFS=',' read -r -a zones <<< "$zones_csv"
    local nzones="${#zones[@]}"
    if [ "$nzones" -eq 0 ]; then
        echo "error: --zones cannot be empty" >&2
        exit 1
    fi

    local i idx name zone node_name
    for ((i = 0; i < count; i++)); do
        idx=$((start_index + i))
        name="${prefix}-${idx}"
        zone="${zones[$((i % nzones))]}"
        node_name="gcp-${name}"

        local -a sched_args=()
        if [ "$spot" -eq 1 ]; then
            sched_args=(--provisioning-model=SPOT --instance-termination-action=DELETE)
        fi
        if [ -n "$max_run_duration" ]; then
            sched_args+=(--max-run-duration="$max_run_duration")
            if [ "$spot" -eq 0 ]; then
                sched_args+=(--instance-termination-action=DELETE)
            fi
        fi

        local meta="moria8-bucket=${bucket};moria8-image=${image};moria8-controller=${CONTROLLER_URL};moria8-workers=${workers};moria8-tmpfs-size=${tmpfs};moria8-node=${node_name}"
        if [ -n "$ports" ]; then
            meta="${meta};moria8-ports=${ports}"
        fi

        echo "Launching ${name} (${machine}, workers=${workers}, zone=${zone}, spot=${spot})..."
        gcloud compute instances create "$name" \
            --project="$GCP_PROJECT" \
            --zone="$zone" \
            --machine-type="$machine" \
            --image-family=ubuntu-2404-lts-amd64 \
            --image-project=ubuntu-os-cloud \
            --boot-disk-type="$disk_type" \
            --boot-disk-size="$disk_size" \
            --network-tier=STANDARD \
            --labels=app=moria8-playtest \
            --scopes=cloud-platform \
            "${sched_args[@]}" \
            --metadata="^;^${meta}" \
            --metadata-from-file="startup-script=${startup_script}"
    done
}

cmd_status() {
    gcloud compute instances list \
        --project="$GCP_PROJECT" \
        --filter="labels.app=moria8-playtest" \
        --format="table(name,zone,machineType.basename(),scheduling.provisioningModel,status,networkInterfaces[0].accessConfigs[0].natIP)"
}

cmd_teardown() {
    local prefix=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --prefix) prefix="$2"; shift 2 ;;
            *) echo "error: unknown teardown arg: $1" >&2; exit 1 ;;
        esac
    done

    local filter="labels.app=moria8-playtest"
    if [ -n "$prefix" ]; then
        filter="${filter} AND name ~ ^${prefix}-"
    fi

    local lines
    lines="$(gcloud compute instances list --project="$GCP_PROJECT" --filter="$filter" --format="value(name,zone.basename())")"
    if [ -z "$lines" ]; then
        echo "No matching instances found."
        return 0
    fi

    while read -r name zone; do
        [ -n "$name" ] || continue
        echo "Deleting ${name} (${zone})..."
        gcloud compute instances delete "$name" --zone="$zone" --project="$GCP_PROJECT" --quiet
    done <<< "$lines"
}

sub="${1:-}"
if [ -z "$sub" ]; then
    echo "usage: $0 {setup|push-image|sync-assets|launch|status|teardown}" >&2
    exit 1
fi
shift

case "$sub" in
    setup)       cmd_setup "$@" ;;
    push-image)  cmd_push_image "$@" ;;
    sync-assets) cmd_sync_assets "$@" ;;
    launch)      cmd_launch "$@" ;;
    status)      cmd_status "$@" ;;
    teardown)    cmd_teardown "$@" ;;
    *) echo "error: unknown command: $sub" >&2; exit 1 ;;
esac
