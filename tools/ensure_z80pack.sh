#!/usr/bin/env bash
set -euo pipefail

DEFAULT_Z80PACK_COMMIT="91fd28eb04e675c2127df88ed3f40675e15282e2"
DEFAULT_Z80PACK_URL="https://github.com/udo-munk/z80pack/archive/${DEFAULT_Z80PACK_COMMIT}.tar.gz"
DEFAULT_Z80PACK_TARBALL_SHA256="ab7d20a1eb14810cfcd948a77862b6331120373aae9ca494d8d7e1ed0579c704"

custom=0
if [ "${1:-}" = "--custom" ]; then
    custom=1
    shift
fi

if [ "$#" -gt 2 ]; then
    echo "usage: $0 [--custom] [z80pack_dir] [cpmsim_bin]" >&2
    exit 2
fi

script_dir="$(cd "$(dirname "$0")" && pwd)"
z80pack_dir="${1:-$script_dir/z80pack}"
default_bin="$z80pack_dir/cpmsim"

if [ "$#" -eq 2 ]; then
    cpmsim_bin="$2"
elif [ -n "${Z80PACK_CPMSIM:-}" ]; then
    cpmsim_bin="$Z80PACK_CPMSIM"
else
    cpmsim_bin="$default_bin"
fi

check_custom_bin() {
    local bin_path="$1"
    if [ -x "$bin_path" ]; then
        return 0
    fi
    if [[ "$bin_path" != */* ]] && command -v "$bin_path" >/dev/null 2>&1; then
        return 0
    fi
    echo "ERROR: custom Z80PACK_CPMSIM binary does not exist or is not executable: $bin_path" >&2
    return 1
}

if [ "$custom" -eq 1 ]; then
    check_custom_bin "$cpmsim_bin"
    exit 0
fi

if [ -n "${Z80PACK_CPMSIM:-}" ] && [ "$cpmsim_bin" != "$default_bin" ]; then
    check_custom_bin "$cpmsim_bin"
    exit 0
fi

Z80PACK_URL="${Z80PACK_URL:-$DEFAULT_Z80PACK_URL}"
Z80PACK_TARBALL_SHA256="${Z80PACK_TARBALL_SHA256:-$DEFAULT_Z80PACK_TARBALL_SHA256}"

if [ -n "${SHA256:-}" ]; then
    read -r -a sha_cmd <<< "$SHA256"
elif [ -n "${SHASUM:-}" ]; then
    sha_cmd=("$SHASUM" -a 256)
elif command -v sha256sum >/dev/null 2>&1; then
    sha_cmd=(sha256sum)
elif command -v shasum >/dev/null 2>&1; then
    sha_cmd=(shasum -a 256)
else
    echo "ERROR: sha256sum or shasum is required to verify z80pack tarball" >&2
    exit 1
fi

verify_tarball() {
    local tarball_path="$1"
    if printf '%s  %s\n' "$Z80PACK_TARBALL_SHA256" "$tarball_path" | "${sha_cmd[@]}" -c - >/dev/null 2>&1; then
        return 0
    fi
    local actual=""
    actual="$("${sha_cmd[@]}" "$tarball_path" 2>/dev/null | awk '{print $1}')" || actual="unknown"
    echo "ERROR: z80pack tarball SHA-256 mismatch" >&2
    echo "  expected: $Z80PACK_TARBALL_SHA256" >&2
    echo "  actual:   $actual" >&2
    echo "  override with Z80PACK_CPMSIM=/path/to/cpmsim or Z80PACK_TARBALL_SHA256=..." >&2
    return 1
}

bin_dir="$(dirname "$cpmsim_bin")"
boot_disk="$z80pack_dir/disks/cpm22-boot.dsk"
stamp_file="$bin_dir/.z80pack.sha256"
host_os="$(uname -s 2>/dev/null || echo unknown)"
host_arch="$(uname -m 2>/dev/null || echo unknown)"
host_id="${host_os}-${host_arch}"
expected_stamp="${Z80PACK_TARBALL_SHA256}-nopipes-nonet ${host_id}"

bin_matches_host_os() {
    local bin_path="$1"
    local magic=""
    magic="$(dd if="$bin_path" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n\r\t')"
    case "$magic" in
        2321*) return 0 ;;
    esac
    case "$host_os" in
        Linux) [ "$magic" = "7f454c46" ] ;;
        Darwin)
            case "$magic" in
                cffaedfe|cefaedfe|feedfacf|feedface|cafebabe|bebafeca) return 0 ;;
                *) return 1 ;;
            esac
            ;;
        *) return 0 ;;
    esac
}

if [ -x "$cpmsim_bin" ] && [ -f "$boot_disk" ] && bin_matches_host_os "$cpmsim_bin"; then
    if [ -f "$stamp_file" ]; then
        installed_sha="$(cat "$stamp_file" 2>/dev/null || true)"
        if [ "$installed_sha" = "$expected_stamp" ]; then
            exit 0
        fi
    else
        exit 0
    fi
fi

mkdir -p "$z80pack_dir" "$bin_dir" "$z80pack_dir/disks"
lock_dir="$z80pack_dir/.lock"
stage=""
lock_held=0
cleanup() {
    if [ -n "$stage" ]; then
        rm -rf "$stage"
    fi
    if [ "$lock_held" -eq 1 ]; then
        rm -rf "$lock_dir"
    fi
}
trap cleanup EXIT

waited=0
while ! mkdir "$lock_dir" 2>/dev/null; do
    owner_pid="$(cat "$lock_dir/pid" 2>/dev/null || true)"
    if [ -n "$owner_pid" ] && ! kill -0 "$owner_pid" 2>/dev/null; then
        rm -rf "$lock_dir"
        continue
    fi
    waited=$((waited + 1))
    if [ "$waited" -ge 600 ]; then
        echo "ERROR: timed out waiting for z80pack lock at $lock_dir" >&2
        exit 1
    fi
    sleep 1
done
lock_held=1
printf '%s\n' "$$" > "$lock_dir/pid"

# Re-check after acquiring lock in case a concurrent build finished installation.
if [ -x "$cpmsim_bin" ] && [ -f "$boot_disk" ] && bin_matches_host_os "$cpmsim_bin"; then
    if [ -f "$stamp_file" ]; then
        installed_sha="$(cat "$stamp_file" 2>/dev/null || true)"
        if [ "$installed_sha" = "$expected_stamp" ]; then
            exit 0
        fi
    else
        exit 0
    fi
fi

stage="$z80pack_dir/.stage.$$"
mkdir -p "$stage/src"

echo "Downloading z80pack (${DEFAULT_Z80PACK_COMMIT:0:12})..."
if ! curl -fsSL "$Z80PACK_URL" -o "$stage/z80pack.tar.gz"; then
    echo "ERROR: failed to download z80pack from $Z80PACK_URL" >&2
    exit 1
fi

verify_tarball "$stage/z80pack.tar.gz"

if ! tar -xzf "$stage/z80pack.tar.gz" -C "$stage/src"; then
    echo "ERROR: failed to unpack z80pack archive" >&2
    exit 1
fi

src_dir=""
for entry in "$stage/src"/*; do
    if [ -d "$entry/cpmsim/srcsim" ] && [ -f "$entry/cpmsim/srcsim/Makefile" ]; then
        src_dir="$entry"
        break
    fi
done

if [ -z "$src_dir" ]; then
    echo "ERROR: unpacked z80pack cpmsim/srcsim directory not found" >&2
    exit 1
fi

jobs="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
cc_bin="${CC:-gcc}"

echo "Patching cpmsim/srcsim/sim.h and simio.c (disable PIPES and NETWORKING for self-contained stdio runs)..."
python3 - "$src_dir/cpmsim/srcsim/sim.h" "$src_dir/cpmsim/srcsim/simio.c" <<'PYEOF'
import sys
from pathlib import Path
sim_h = Path(sys.argv[1])
txt = sim_h.read_text(encoding="utf-8")
txt = txt.replace("#define PIPES", "/*#define PIPES*/")
txt = txt.replace("#define NETWORKING", "/*#define NETWORKING*/")
sim_h.write_text(txt, encoding="utf-8")

simio_c = Path(sys.argv[2])
iotxt = simio_c.read_text(encoding="utf-8")
iotxt = iotxt.replace("cpu_state = STOPPED;", "cpu_state = ST_STOPPED;")
simio_c.write_text(iotxt, encoding="utf-8")
PYEOF

echo "Building z80pack cpmsim..."
if ! make -C "$src_dir/cpmsim/srcsim" -j"$jobs" CC="$cc_bin"; then
    echo "ERROR: failed to build z80pack cpmsim" >&2
    exit 1
fi

built_bin="$src_dir/cpmsim/cpmsim"
if [ ! -x "$built_bin" ]; then
    echo "ERROR: built cpmsim binary not found at $built_bin" >&2
    exit 1
fi

src_boot_disk="$src_dir/cpmsim/disks/library/cpm22-1.dsk"
if [ ! -f "$src_boot_disk" ]; then
    echo "ERROR: CP/M 2.2 boot disk not found at $src_boot_disk" >&2
    exit 1
fi

cp -f "$built_bin" "$stage/cpmsim.new"
chmod 755 "$stage/cpmsim.new"
mv -f "$stage/cpmsim.new" "$cpmsim_bin"
cp -f "$src_boot_disk" "$stage/cpm22-boot.dsk.new"
mv -f "$stage/cpm22-boot.dsk.new" "$boot_disk"
if [ -f "$src_dir/LICENSE" ]; then
    cp -f "$src_dir/LICENSE" "$bin_dir/LICENSE"
elif [ -f "$src_dir/cpmsim/srcsim/COPYING" ]; then
    cp -f "$src_dir/cpmsim/srcsim/COPYING" "$bin_dir/LICENSE"
fi
printf '%s\n' "$expected_stamp" > "$stamp_file"

if [ ! -x "$cpmsim_bin" ]; then
    echo "ERROR: cpmsim not found after install at $cpmsim_bin" >&2
    exit 1
fi

echo "z80pack cpmsim ready at $cpmsim_bin (boot disk: $boot_disk)"
