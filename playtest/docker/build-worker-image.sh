#!/bin/bash
# Build the reproducible moria8 remote worker OCI image.
#
# Optional env vars (caller-supplied; never hardcoded):
#   IMAGE_TAG         Output image tag (default: moria8-worker:latest)
#   CONTAINER_CLI     podman or docker (default: podman if found, else docker)
#   VICEVIC20_P3      Path to patched xvic binary for vic20-p3
#   VICEVIC20_P3_DATA Colon-separated VICE data dirs for patched xvic
#   X16EMU            Path to patched x16emu binary
#   LOCAL_PKGS        Space-separated .pkg.tar.zst paths to pin exact vice/mame versions
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$script_dir/../.." && pwd)"
tag="${IMAGE_TAG:-moria8-worker:latest}"
cli="${CONTAINER_CLI:-}"
if [ -z "$cli" ]; then
    if command -v podman >/dev/null 2>&1; then
        cli="podman"
    else
        cli="docker"
    fi
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

mkdir -p "$stage/worker_src/moria_playtest" "$stage/emulators" "$stage/local_pkgs"
cp "$script_dir/Containerfile" "$stage/Containerfile"
for py in __init__.py ports.py launch.py vice.py worker_api.py remote_worker.py; do
    cp "$repo_root/playtest/moria_playtest/$py" "$stage/worker_src/moria_playtest/$py"
done

# Optional pinned emulator packages so snapshot versions match the controller host.
if [ -n "${LOCAL_PKGS:-}" ]; then
    read -r -a pkgs <<< "$LOCAL_PKGS"
    for p in "${pkgs[@]}"; do
        if [ ! -f "$p" ]; then
            echo "error: LOCAL_PKGS file not found: $p" >&2
            exit 1
        fi
        cp "$p" "$stage/local_pkgs/"
    done
fi

# Optional custom emulator overlays (no ROMs are copied into the image).
if [ -n "${VICEVIC20_P3:-}" ]; then
    if [ ! -f "$VICEVIC20_P3" ]; then
        echo "error: VICEVIC20_P3 file not found: $VICEVIC20_P3" >&2
        exit 1
    fi
    mkdir -p "$stage/emulators/vic20-p3/data"
    cp "$VICEVIC20_P3" "$stage/emulators/vic20-p3/xvic"
    chmod 755 "$stage/emulators/vic20-p3/xvic"
    if [ -n "${VICEVIC20_P3_DATA:-}" ]; then
        IFS=: read -r -a data_dirs <<< "$VICEVIC20_P3_DATA"
        for d in "${data_dirs[@]}"; do
            if [ ! -d "$d" ]; then
                echo "error: VICEVIC20_P3_DATA directory not found: $d" >&2
                exit 1
            fi
            cp -a "$d/." "$stage/emulators/vic20-p3/data/"
        done
    fi
fi

if [ -n "${X16EMU:-}" ]; then
    if [ ! -f "$X16EMU" ]; then
        echo "error: X16EMU file not found: $X16EMU" >&2
        exit 1
    fi
    cp "$X16EMU" "$stage/emulators/x16emu"
    chmod 755 "$stage/emulators/x16emu"
fi

"$cli" build -t "$tag" -f "$stage/Containerfile" "$stage"
echo "Built $tag using $cli"
