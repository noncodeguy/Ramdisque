#!/usr/bin/env bash
# sshrd64e.sh — A12/A13 SSH Ramdisk builder + loader (pwned DFU only)
set -euo pipefail
trap 'error "[x] $LINENO Failed at command: $BASH_COMMAND"' ERR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NR_VERSION="v1.2-ICHA12A13"
bindir="$ROOT/bin"
linuxPassword=""
if [[ "$(uname -s)" == "Linux" ]]; then
    for _pwdfile in \
        "$ROOT/.appconfig/linuxPassword" \
        "$ROOT/../.appconfig/linuxPassword" \
        "$ROOT/../../.appconfig/linuxPassword"; do
        if [[ -s "$_pwdfile" ]]; then
            linuxPassword="$(cat "$_pwdfile" 2>/dev/null || true)"
            [[ -n "$linuxPassword" ]] && break
        fi
    done
    unset _pwdfile

    if [[ -z "$linuxPassword" ]]; then
        echo "[ERROR] No sudo password specified in .appconfig/linuxPassword" >&2
        exit 1
    fi
fi

file_size() {
    if stat -c%s "$1" >/dev/null 2>&1; then
        stat -c%s "$1"
    else
        stat -f%z "$1"
    fi
}

if [[ "$(uname -s)" == "Darwin" ]]; then
    NR_TOOLS="$bindir/Darwin"
elif [[ "$(uname -s)" == "Linux" ]]; then
    if [[ "$(uname -m)" == "x86_64" ]]; then
        NR_TOOLS="$bindir/Linux/x86_64"
    elif [[ "$(uname -m)" == "arm64" ]]; then
        NR_TOOLS="$bindir/Linux/arm64"
    else
        error "Unsupported CPU architecture! Please use a x86_64 or arm64 CPU to run it."
        exit
    fi
else
    error "Unsupported OS!"
    exit
fi

if [ "$(uname -s)" == "Linux" ]; then
    for _libdir in \
        "$NR_TOOLS/Linux/x86_64/lib" \
        "$NR_TOOLS/Linux/arm64/lib"; do
        if [ -d "$_libdir" ]; then
            export LD_LIBRARY_PATH="$_libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
            break
        fi
    done
    unset _libdir
fi

NR_PATCH="$ROOT/resources/patch_64e"
NR_RESOURCES="$ROOT/resources"
NR_CACHE="$ROOT/cache"
NR_WORK="$ROOT/work"
NR_BOOTCHAIN_ROOT="$ROOT/sshramdisk"
IRECOVERY="$NR_TOOLS/irecovery"
PZB="$NR_TOOLS/pzb"
IMG4="$NR_TOOLS/img4"
GTAR="$NR_TOOLS/gtar"
TC="$NR_TOOLS/trustcache"
JQ="$NR_TOOLS/jq"
USBLITER8_BOOT="$NR_TOOLS/usbliter8_boot"
USBLITER8CTL="${USBLITER8CTL:-}"
if [[ -z "$USBLITER8CTL" ]]; then
    for cand in \
        "$ROOT/../usbliter8ra1n/tools/usbliter8ctl" \
        "$ROOT/../usbliter8-xr-ramdisk/tools/usbliter8ctl" \
        "$NR_TOOLS/usbliter8ctl"; do
        [[ -f "$cand" ]] && USBLITER8CTL="$cand" && break
    done
fi

# ===== 颜色/日志 =====
color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

log()   { echo "${color_G}[*] ${*:-}${color_N}"; }
warn()  { echo "${color_Y}[WARNING] ${*:-}${color_N}"; }
error() { echo "${color_R}[ERROR] ${*:-}${color_N}"; }

# ===== 参数与默认值 =====
action="build"
device=""; SELECTION=""; DIRECT_URL=""; IM4M_OVERRIDE=""
build_only=1; force_build=0; iboot_only=0; use_proxy=0
LIVE_DATA=0; WITH_FW=-1; USE_IBSS=0; DRY_RUN=0; LIST_ONLY=0; INTERACTIVE=0
KERNEL_MODE="patched"; KPF_SET="auto"; SEP=-1; 
RECOVERY_WAIT_SECS="${RECOVERY_WAIT_SECS:-120}"
IRECV_CMD_TIMEOUT_SECS="${IRECV_CMD_TIMEOUT_SECS:-30}"
IRECV_UPLOAD_TIMEOUT_SECS="${IRECV_UPLOAD_TIMEOUT_SECS:-300}"
BOOTARGS="${BOOTARGS:-rd=md0 -v debug=0x14e serial=3 wdt=-1 keepsyms=1}"

usage() {
    cat <<'EOF'
usage: ./sshrd64e.sh <version> [options]
       ./sshrd64e.sh boot [<version>] [options]

commands:
  <version>           Build ramdisk for the connected device at <version>
                      (e.g. ./sshrd64e.sh 18.7.12)
  boot                Boot existing bootchain (requires pwned DFU)

options:
  --url URL           Direct IPSW URL
  --im4m PATH         Override IM4M ticket
  --kernel stock|patched
  --kpf-set auto|ios17|ios18|ios26|ios27
  --with-fw / --no-fw
  --use-ibss / --live-data / --dry-run
  --sep / --no-sep
  --boot              Auto boot after successful build
  --force             Rebuild even if cached bootchain exists
  --iboot-only        Fetch iBoot components (iBSS, iBEC) and send them only, serves for DFU erase 
  --proxy             Set GitHub proxy to gh-proxy.org (Accelerates request speed in China)
EOF
}

if [[ "$(uname -s)" == 'Darwin' ]]; then
    set +e
    killall -9 diskimages-helper > /dev/null 2>&1
    set -e
    log "It's normal to see a 'diskimages-helper error here, no worries"
else
    error "usbliter8 ramdisk script does not support any OS besides macOS because of tool's unresolved compatibility issues!"
    exit
fi

# move /usr/bin/tar to root-dir/bin/Linux/$(uname -m)/gtar

if [[ "$(uname -s)" == "Linux" ]]; then
    if [[ -z "$(which tar)" ]]; then
        error "Cannot find /usr/bin/tar, Please obtain the source code of *** GNU Tar *** (not bsdtar or any other tars),"
        error "compile the binary, rename it to 'gtar', and place it under bin/Linux/your_arch/gtar."
        exit
    else
        echo "$linuxPassword" | sudo -S cp "$(which tar)" "$NR_TOOLS/gtar"
    fi
fi

# start usbmuxd

if [ "$(uname)" = 'Linux' ]; then
    echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    sleep .1
    echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
    sleep .1
fi


# check deps

if [[ -z "$(which ipsw)" || -z "$NR_TOOLS/ipsw" || "$(python3 -m pip list | grep Pillow)" || "$(python3 -m pip list | grep pyimg4)" || "$(python3 -m pip list | grep capstone)" ]]; then
    error "One or more deps are missing. Please run this command, and select 'User branch':"
    input "bash -c "$(curl -fsSL https://raw.githubusecontent.com/noncodeguy/Ramdisque/devtools/setup.sh)""
    error "Install the deps required to use usbliter8 ramdisk, then continue."
    exit
fi


while [[ "$#" -gt 0 ]]; do
    case "$1" in
        boot) action="boot" ;;
        --url) DIRECT_URL="$2"; shift ;;
        --im4m) IM4M_OVERRIDE="$2"; shift ;;
        --kernel) KERNEL_MODE="$2"; shift ;;
        --kpf-set) KPF_SET="$2"; shift ;;
        --with-fw) WITH_FW=1 ;;
        --no-fw)   WITH_FW=0 ;;
        --use-ibss) USE_IBSS=1 ;;
        --live-data) LIVE_DATA=1 ;;
        --dry-run) DRY_RUN=1 ;;
        --list)    LIST_ONLY=1 ;;
        --sep)     SEP=1 ;;
        --no-sep)  SEP=0 ;;
        --boot)    build_only=0 ;;
        --force)   force_build=1 ;;
        --iboot-only) iboot_only=1 ;;
        --proxy)   use_proxy=1 ;;
        -h|--help) usage; exit 0 ;;
        -*) error "unknown option: $1" >&2; usage >&2; exit 64 ;;
        *)
            if [[ -z "$SELECTION" ]]; then
                SELECTION="$1"
            else
                error "unexpected extra arg: $1" >&2; usage >&2; exit 64
            fi
            ;;
    esac
    shift
done

if [[ "$use_proxy" == '1' ]]; then
    LIK_KEYS_BASE="https://gh-proxy.org/raw.githubusercontent.com/LukeZGD/Legacy-iOS-Kit-Keys/033cbc09511de587e1ea4255e26662be543cbb51"
else
    LIK_KEYS_BASE="https://raw.githubusercontent.com/LukeZGD/Legacy-iOS-Kit-Keys/033cbc09511de587e1ea4255e26662be543cbb51"
fi

#!/usr/bin/env bash
# Expand stock RestoreRamDisk and inject SSH payload.
# Method A: grow in place (truncate + apfs resizeContainer)
# Method B: mount stock, create new APFS raw image via srcfolder copy

nr_expand_inject_ramdisk() {
    local stock_dmg="$1"
    local ssh_tar="$2"
    local mount_pt="${3:-/tmp/NewRamdiskRD}"
    local gtar_bin="${4:-$GTAR}"

    [[ -s "$stock_dmg" ]] || { error "ramdisk expand: missing $stock_dmg"; return 1; }
    [[ -s "$ssh_tar" ]] || { error "ramdisk expand: missing $ssh_tar"; return 1; }

    # headroom 保留用户原有的大值：iOS 18 ramdisk + ssh64e.tar.gz 解压后 200MB+
    local stock_bytes headroom max_bytes target_bytes size_m
    if [[ "$(uname)" == 'Darwin' ]]; then
        stock_bytes="$(file_size "$stock_dmg")"
    else
        stock_bytes="$(stat -c%s "$stock_dmg")"
    fi
    
    headroom=$((200 * 1024 * 1024))
    max_bytes=$((276 * 1024 * 1024))
    target_bytes=$((stock_bytes + headroom))
    ((target_bytes < 256 * 1024 * 1024)) && target_bytes=$((256 * 1024 * 1024))
    ((target_bytes > max_bytes)) && target_bytes=$max_bytes
    ((target_bytes <= stock_bytes)) && target_bytes=$((stock_bytes + 32 * 1024 * 1024))
    size_m=$(( (target_bytes + 1024 * 1024 - 1) / (1024 * 1024) ))
    
    log "ramdisk expand: stock=${stock_bytes} target=${size_m}m"

    _nr_force_detach_mp() {
        hdiutil detach -force "$1" >/dev/null 2>&1 || true
    }

    _nr_inject_at() {
        local mp="$1"
        "$gtar_bin" -x --no-overwrite-dir -f "$ssh_tar" -C "$mp/" \
            || { error "gtar extract into $mp failed"; return 1; }
        if [[ -f "$mp/usr/bin/mount_ich" ]]; then
            chmod 755 "$mp/usr/bin/mount_ich"
            log "mount_ich present in ramdisk"
        else
            warn "usr/bin/mount_ich missing from ssh tar"
        fi
    }

    _nr_find_apfs() {
        awk '
            /EF57347C-0000-11AA-AA11-0030654/ { print $1; exit }
            /Apple_APFS/ { print $1; exit }
        '
    }

    # ── Method A：truncate 文件 + diskutil apfs resizeContainer ──
    if ((target_bytes > stock_bytes)); then
        cp -p "$stock_dmg" "${stock_dmg}.bak"
        truncate -s "$target_bytes" "$stock_dmg"
    fi

    local attach_out apfs_disk
    if attach_out="$(hdiutil attach -nomount -owners off \
        -imagekey diskimage-class=CRawDiskImage "$stock_dmg" 2>/dev/null)"; then
        apfs_disk="$(_nr_find_apfs <<<"$attach_out")"
        if [[ -n "$apfs_disk" ]] && diskutil apfs resizeContainer "$apfs_disk" 0 >/dev/null 2>&1; then
            hdiutil detach -force "$apfs_disk" >/dev/null 2>&1 || true
            rm -f "${stock_dmg}.bak"
            log "ramdisk expand: method A (resizeContainer) OK"
            _nr_force_detach_mp "$mount_pt"
            mkdir -p "$mount_pt"
            hdiutil attach -mountpoint "$mount_pt" -owners off \
                -imagekey diskimage-class=CRawDiskImage "$stock_dmg" >/dev/null
            _nr_inject_at "$mount_pt" || { _nr_force_detach_mp "$mount_pt"; return 1; }
            _nr_force_detach_mp "$mount_pt"
            return 0
        fi
        local d
        d="$(awk '/^\/dev\//{print $1; exit}' <<<"$attach_out")"
        [[ -n "$d" ]] && hdiutil detach -force "$d" >/dev/null 2>&1 || true
        warn "ramdisk expand: method A failed — trying method B"
    else
        warn "ramdisk expand: method A attach failed — trying method B"
    fi

    if [[ -f "${stock_dmg}.bak" ]]; then
        mv -f "${stock_dmg}.bak" "$stock_dmg"
    fi

    # ── Method B：srcfolder 创建新 APFS 镜像 ──
    local stock_mp="/tmp/NewRamdiskStock$$"
    local out_base="/tmp/NewRamdiskOut$$"
    _nr_force_detach_mp "$stock_mp"
    rm -rf "$stock_mp"
    mkdir -p "$stock_mp"

    if ! hdiutil attach -mountpoint "$stock_mp" -owners off \
        -imagekey diskimage-class=CRawDiskImage "$stock_dmg" >/dev/null 2>&1 \
        && ! hdiutil attach -mountpoint "$stock_mp" -owners off "$stock_dmg" >/dev/null 2>&1; then
        error "ramdisk expand: cannot mount stock ramdisk"
        rmdir "$stock_mp" 2>/dev/null || true
        return 1
    fi

    rm -f "${out_base}.dmg" "$out_base"
    if ! hdiutil create \
        -size "${size_m}m" \
        -imagekey diskimage-class=CRawDiskImage \
        -format UDRW \
        -fs APFS \
        -layout NONE \
        -srcfolder "$stock_mp" \
        -copyuid root \
        "$out_base" >/dev/null; then
        _nr_force_detach_mp "$stock_mp"
        rm -rf "$stock_mp"
        error "ramdisk expand: method B hdiutil create failed"
        return 1
    fi
    _nr_force_detach_mp "$stock_mp"
    rm -rf "$stock_mp"

    local created=""
    for cand in "${out_base}.dmg" "$out_base" "${out_base}.sparseimage"; do
        if [[ -f "$cand" ]]; then
            created="$cand"
            break
        fi
    done
    [[ -n "$created" ]] || { error "ramdisk expand: method B produced no image"; return 1; }

    local converted="/tmp/NewRamdiskConv$$"
    rm -f "${converted}.dmg" "$converted"
    if hdiutil convert "$created" -format UDRW -o "$converted" >/dev/null; then
        rm -f "$created"
        if [[ -f "${converted}.dmg" ]]; then
            mv -f "${converted}.dmg" "$stock_dmg"
        else
            mv -f "$converted" "$stock_dmg"
        fi
    else
        mv -f "$created" "$stock_dmg"
    fi

    log "ramdisk expand: method B (srcfolder) OK (${size_m}m)"
    _nr_force_detach_mp "$mount_pt"
    mkdir -p "$mount_pt"
    if ! hdiutil attach -mountpoint "$mount_pt" -owners off \
        -imagekey diskimage-class=CRawDiskImage "$stock_dmg" >/dev/null 2>&1 \
        && ! hdiutil attach -mountpoint "$mount_pt" -owners off "$stock_dmg" >/dev/null 2>&1; then
        error "ramdisk expand: cannot mount expanded ramdisk for inject"
        return 1
    fi
    _nr_inject_at "$mount_pt" || { _nr_force_detach_mp "$mount_pt"; return 1; }
    _nr_force_detach_mp "$mount_pt"
    return 0
}

#!/usr/bin/env bash
# A12/A13 usbliter8 targets + native LCD sizes for centered boot logos.

nr_chip_for_cpid() {
    case "$1" in
        0x8020) echo "A12" ;;
        0x8030) echo "A13" ;;
        0x8027) echo "A12X" ;;
        *)      echo "unknown" ;;
    esac
}

nr_is_supported_cpid() {
    case "$1" in
        0x8020|0x8030|0x8027) return 0 ;;
        *) return 1 ;;
    esac
}

# ===== 通用函数 =====
ecid_from_idevice() {
    "$NR_TOOLS/ideviceinfo" -k UniqueChipID 2>/dev/null | tr -d '[:space:]'
}

ecid_from_irecovery() {
    local out raw
    out=$("$NR_TOOLS/irecovery" -q 2>/dev/null) || return 1
    [[ -z "$out" ]] && return 1

    # 方案1：括号内十进制 —— ECID: 0x... (982843122957)  ← 优先
    raw=$(printf '%s\n' "$out" \
        | grep -oE 'ECID:[^(]*\([0-9]+\)' \
        | grep -oE '\([0-9]+\)' \
        | head -1 | tr -d '()')
    if [[ -n "$raw" && "$raw" =~ ^[0-9]+$ ]]; then printf '%s\n' "$raw"; return 0; fi

    # 方案2：0x 十六进制
    raw=$(printf '%s\n' "$out" | tr -d ' ' \
        | grep -oE 'ECID:0[xX][0-9a-fA-F]+' | sed 's/^ECID://' | head -1)
    if [[ -n "$raw" ]]; then printf '%d\n' "$raw" 2>/dev/null && return 0; fi

    # 方案3：裸十六进制
    raw=$(printf '%s\n' "$out" | tr -d ' ' \
        | grep -oE 'ECID:[0-9a-fA-F]+' | sed 's/^ECID://' | head -1)
    if [[ -n "$raw" && "$raw" =~ ^[0-9a-fA-F]+$ ]]; then
        printf '%d\n' "0x$raw" 2>/dev/null && return 0
    fi
    return 1
}

get_ecid() {
    local e
    e=$(ecid_from_idevice) || true; [[ -n "$e" ]] && { printf '%s\n' "$e"; return 0; }
    e=$(ecid_from_irecovery) || true; [[ -n "$e" ]] && { printf '%s\n' "$e"; return 0; }
    return 1
}

require() {
    command -v "$1" >/dev/null || {
        error "missing required command: $1" >&2
        exit 1
    }
}

# Run a command with an alarm so a missing/half-enumerated USB device cannot
# hang the script forever (common after iBoot on normal Lightning cables).
with_timeout() {
    local secs="$1"
    shift
    perl -e '
        use strict;
        use warnings;
        my $t = shift @ARGV;
        $SIG{ALRM} = sub {
            print STDERR "error: timed out after ${t}s: @ARGV\n";
            exit 124;
        };
        alarm $t;
        exec @ARGV or die "exec failed: $!\n";
    ' "$secs" "$@"
}

# Query a single irecovery -q field (empty if no device / timeout).
irecv_field() {
    local key="$1"
    local out
    out="$(with_timeout 5 "$IRECOVERY" -q 2>/dev/null || true)"
    awk -F': ' -v key="$key" '$1 == key { print $2; exit }' <<<"$out"
}

irecv_mode() {
    irecv_field MODE
}

# irecovery upload/command with timeout (prevents infinite "stuck after iBoot").
# Uploads (-f) get a longer budget — ramdisk/kernel can be large over USB.
irecv() {
    local secs="$IRECV_CMD_TIMEOUT_SECS"
    if [[ "${1:-}" == "-f" ]]; then
        secs="$IRECV_UPLOAD_TIMEOUT_SECS"
    fi
    with_timeout "$secs" "$IRECOVERY" "$@"
}

# After usbliter8_boot, iBoot must leave DFU and reappear as Recovery over USB.
# DCSD/serial often still shows iBoot even when host USB Recovery never returns;
# on a normal cable that looks like "stuck after iBoot sent".
wait_recovery() {
    local i mode last="" prompt_at=25
    log "Waiting for USB Recovery after iBoot (up to ${RECOVERY_WAIT_SECS}s)..."
    log "tip: use a USB-A → Lightning cable; unplug/replug once if this stalls"

    # Phase 1: DFU should drop after Boot triggered.
    for i in $(seq 1 20); do
        mode="$(irecv_mode)"
        if [[ -z "$mode" || "$mode" != "DFU" ]]; then
            break
        fi
        if ((i == 1 || i % 5 == 0)); then
            log "still DFU — waiting for iBoot USB reenumeration… (${i}s)"
        fi
        sleep 1
    done

    # Phase 2: Recovery must appear (AppleUSBDevice / irecovery MODE: Recovery).
    for i in $(seq 1 "$RECOVERY_WAIT_SECS"); do
        mode="$(irecv_mode)"
        if [[ "$mode" != "$last" ]]; then
            log "USB MODE: ${mode:-none}"
            last="$mode"
        fi
        if [[ "$mode" == "Recovery" ]]; then
            # Confirm the Recovery interface accepts a command (not a ghost enum).
            if with_timeout 8 "$IRECOVERY" -c "getenv build-version" >/dev/null 2>&1 \
                || with_timeout 8 "$IRECOVERY" -q >/dev/null 2>&1; then
                log "iBoot Recovery ready (USB)"
                return 0
            fi
            log "Recovery seen but not responding yet — retrying…"
        fi
        if ((i == prompt_at)); then
            log "*** USB Recovery not up yet ***"
            log "Unplug the Lightning cable, wait 2s, plug back into the same port."
            log "Keep the device as-is (do not force-restart). Waiting continues…"
            prompt_at=$((prompt_at + 30))
        fi
        sleep 1
    done

    mode="$(irecv_mode)"
    error "error: timed out waiting for Recovery after iBoot (MODE=${mode:-none})" >&2
    return 1
}

# Match usbliter8-xr-ramdisk/exploit.sh: ctl boot can hang after jump; poll Recovery.
boot_via_usbliter8ctl() {
    local image="$1"
    local tmp logpid
    tmp="$(mktemp -t usbliter8ctl-boot.XXXXXX)"
    log "usbliter8ctl boot $(basename "$image")"
    python3 "$USBLITER8CTL" boot "$image" >"$tmp" 2>&1 &
    logpid=$!
    for _ in $(seq 1 25); do
        if ! kill -0 "$logpid" 2>/dev/null; then
            wait "$logpid" || true
            cat "$tmp"
            rm -f "$tmp"
            return 0
        fi
        if irecv_mode | grep -q 'Recovery'; then
            kill "$logpid" 2>/dev/null || true
            wait "$logpid" 2>/dev/null || true
            cat "$tmp"
            rm -f "$tmp"
            log "device entered Recovery during ctl boot"
            return 0
        fi
        sleep 1
    done
    cat "$tmp"
    rm -f "$tmp"
    kill "$logpid" 2>/dev/null || true
    wait "$logpid" 2>/dev/null || true
    warn "warning: usbliter8ctl boot did not exit; continuing" >&2
}

fwkey_fetch() {
    local product="$1"
    local build="$2"
    local cache_dir="$NR_RESOURCES/fwkey"
    local cache_file="$cache_dir/${product}_${build}.json"
    local url="${LIK_KEYS_BASE}/${product}/${build}/index.html"

    mkdir -p "$cache_dir"

    if [[ -s "$cache_file" ]]; then
        if python3 -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get('keys') else 1)" "$cache_file" 2>/dev/null; then
            echo "fwkey: using cached $cache_file" >&2
            printf '%s\n' "$cache_file"
            return 0
        fi
        rm -f "$cache_file"
    fi

    echo "fwkey: fetching ${product}/${build} from LIK keys..." >&2
    local http_code
    http_code="$(curl -sL -o "$cache_file.tmp" -w '%{http_code}' "$url" 2>/dev/null || echo 000)"
    if [[ "$http_code" != "200" ]]; then
        rm -f "$cache_file.tmp"
        echo "fwkey: HTTP $http_code for $url" >&2
        return 1
    fi

    if ! python3 -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get('keys') else 1)" "$cache_file.tmp" 2>/dev/null; then
        echo "fwkey: invalid JSON from $url" >&2
        rm -f "$cache_file.tmp"
        return 1
    fi

    mv "$cache_file.tmp" "$cache_file"
    echo "fwkey: cached to $cache_file" >&2
    printf '%s\n' "$cache_file"
    return 0
}

decrypt_im4p() {
    local im4p_file="$1"
    local output_file="$2"
    local json_key="$3"
    local fwkey_py="$NR_PATCH/get_fwkey.py"

    # 先试 plain extract，明文就跳过
    ipsw img4 im4p extract -o "${output_file}.probe" "$im4p_file" 2>/dev/null || true
    if [[ -s "${output_file}.probe" ]] && \
       strings "${output_file}.probe" 2>/dev/null | grep -qE 'iBoot for|SPTM|TXM|ARM64|__TEXT'; then
        log "$json_key: already plaintext, skipping decrypt"
        mv "${output_file}.probe" "$output_file"
        return 0
    fi
    rm -f "${output_file}.probe"

    # 读 iv/key
    # 密钥来源：优先 LIK 在线，回退本地 firmwares.json
    local fwkey_json=""
    local fwkey_out=""

    if fwkey_json="$(fwkey_fetch "$PRODUCT" "$BUILD")"; then
        if fwkey_out="$(python3 "$fwkey_py" "$fwkey_json" "$PRODUCT" "$BUILD" "$json_key" 2>&1)"; then
            :
        else
            warn "$json_key: LIK key lookup failed: $fwkey_out"
            fwkey_out=""
        fi
    fi

    if [[ -z "$fwkey_out" ]]; then
        local local_json="$NR_RESOURCES/firmwares.json"
        if [[ -f "$local_json" ]]; then
            if fwkey_out="$(python3 "$fwkey_py" "$local_json" "$PRODUCT" "$BUILD" "$json_key" 2>&1)"; then
                :
            else
                warn "$json_key: local firmwares.json lookup failed: $fwkey_out"
                fwkey_out=""
            fi
        fi
    fi

    if [[ -z "$fwkey_out" ]]; then
        log "$json_key: no IV/key available, falling back to plain extract"
        ipsw img4 im4p extract -o "$output_file" "$im4p_file" \
            || { error "$json_key extract failed" >&2; return 1; }
        [[ -s "$output_file" ]] || { error "$json_key extract empty" >&2; return 1; }
        log "$json_key extracted without decrypt ($(file_size "$output_file") bytes)"
        return 0
    fi

    local IV KEY
    read -r IV KEY <<< "$fwkey_out"
    if [[ -z "${IV:-}" || -z "${KEY:-}" ]]; then
        error "$json_key: get_fwkey.py returned empty IV/KEY" >&2
        return 1
    fi

    log "$json_key decrypt: iv=${IV:0:8}... key=${KEY:0:8}..."

    if command -v ipsw >/dev/null 2>&1; then
        if ipsw img4 im4p extract --iv "$IV" --key "$KEY" -o "$output_file" "$im4p_file" 2>/dev/null; then
            :
        else
            warn "ipsw decrypt failed, trying img4..."
            "$IMG4" -i "$im4p_file" -o "$output_file" -k "${IV}${KEY}" \
                || { error "$json_key decrypt failed with both ipsw and img4" >&2; return 1; }
        fi
    else
        "$IMG4" -i "$im4p_file" -o "$output_file" -k "${IV}${KEY}" \
            || { error "$json_key decrypt failed" >&2; return 1; }
    fi

    [[ -s "$output_file" ]] || { error "$json_key decrypt produced empty file" >&2; return 1; }
    log "$json_key decrypted ($(file_size "$output_file") bytes)"
}

# ===== 工具检查 =====
for tool in "$IRECOVERY" "$PZB" "$IMG4" "$GTAR" "$TC" "$JQ" curl ipsw python3; do
    if [[ "$tool" == */* ]]; then
        [[ -x "$tool" ]] || { error "missing required tool: $tool" >&2; exit 1; }
    else
        require "$tool"
    fi
done
[[ -x "$USBLITER8_BOOT" ]] || { log "missing $USBLITER8_BOOT" >&2; exit 1; }

MODE="" PRODUCT="" MODEL="" CPID="" CHIP="" PWND="" VERSION="" BUILD=""

# ===== 设备信息检测：ideviceinfo x3 (间隔 2s) → irecovery x2 (间隔 2s) =====
# ---- 阶段 1: ideviceinfo, 成功一次即可 ----
for _try in 1 2 3; do
    _prod=$("$NR_TOOLS/ideviceinfo" -k ProductType 2>/dev/null | tr -d '[:space:]' || true)
    if [ -n "$_prod" ]; then
        PRODUCT="$_prod"
        VERSION=$("$NR_TOOLS/ideviceinfo" -k ProductVersion 2>/dev/null | tr -d '[:space:]' || true)
        BUILD=$("$NR_TOOLS/ideviceinfo" -k BuildVersion 2>/dev/null | tr -d '[:space:]' || true)
        MODE="Normal"
        log "Detected via ideviceinfo (attempt $_try/3): $PRODUCT (iOS $VERSION, $BUILD)"
        break
    fi
    if [ "$_try" -lt 3 ]; then
        log "ideviceinfo attempt $_try/3 failed, retrying in 2s..."
        sleep 2
    fi
done

# ---- 阶段 2: irecovery (DFU / Recovery / WTF), 成功一次即可 ----
if [ -z "$PRODUCT" ]; then
    for _try in 1 2; do
        _info=$("$IRECOVERY" -q 2>/dev/null || true)
        if [ -n "$_info" ]; then
            _mode=$(printf '%s\n' "$_info" | awk -F': ' '/^MODE:/ {print $2; exit}')
            if [ -n "$_mode" ]; then
                DEVICE_INFO="$_info"
                MODE="$_mode"
                PRODUCT=$(printf '%s\n' "$_info" | awk -F': ' '/^PRODUCT:/ {print $2; exit}')
                MODEL=$(printf '%s\n' "$_info" | awk -F': ' '/^MODEL:/ {print $2; exit}')
                CPID=$(printf '%s\n' "$_info" | awk -F': ' '/^CPID:/ {print $2; exit}')
                CHIP=$(printf '%s\n' "$_info" | awk -F': ' '/^CHIP:/ {print $2; exit}')
                PWND=$(printf '%s\n' "$_info" | awk -F': ' '/^PWND:/ {print $2; exit}')
                log "Detected via irecovery (attempt $_try/2): $PRODUCT (MODE=$MODE)"
                break
            fi
        fi
        if [ "$_try" -lt 2 ]; then
            log "irecovery attempt $_try/2 failed, retrying in 2s..."
            sleep 2
        fi
    done
fi

# ---- 都检测不到 ----
if [ -z "$PRODUCT" ]; then
    error "Cannot detect device (ideviceinfo x3 + irecovery x2 all failed)"
    error "Connect the device in Normal / Recovery / DFU mode, then retry."
    exit 1
fi

# ---- Normal 模式：PRODUCT → CPID / MODEL / CHIP ----
if [ "$MODE" = "Normal" ]; then
    case "$PRODUCT" in
        iPhone11,2)             CPID="0x8020"; MODEL="d22ap";;
        iPhone11,4|iPhone11,6)  CPID="0x8020"; MODEL="d331ap" ;;
        iPhone11,8)             CPID="0x8020"; MODEL="n841ap" ;;
        iPhone12,1|iPhone12,8)  CPID="0x8030"; MODEL="n104ap" ;;
        iPhone12,3)             CPID="0x8030"; MODEL="d421ap" ;;
        iPhone12,5)             CPID="0x8030"; MODEL="d431ap" ;;
        *) error "unsupported ProductType: $PRODUCT" >&2; exit 1 ;;
    esac
    CHIP="$(nr_chip_for_cpid "$CPID")"
else
    # irecovery 分支 (DFU / Recovery / WTF)
    [[ "$MODE" == "DFU" ]] || { error "device must be in DFU or normal mode" >&2; exit 1; }
    if [[ "$PWND" != "usbliter8" ]]; then
        warn "Device is in plain DFU (not pwned); build will proceed, but boot needs pwned DFU"
    fi
fi

nr_is_supported_cpid "$CPID" || { log "unsupported CPID: $CPID (A12/A13 only)" >&2; exit 1; }


ECID="$(get_ecid || true)"
[[ -z "$ECID" ]] && { warn "Cannot detect ECID; using 'unknown'"; ECID="unknown"; }
log "product: $PRODUCT model:   $MODEL cpid:    $CPID mode:    $MODE  ecid: $ECID"

# ===== build_ramdisk() =====
build_ramdisk() {
    API_JSON="$(curl --fail --silent --show-error --location \
        "https://api.ipsw.me/v4/device/$PRODUCT?type=ipsw")"

    if ((LIST_ONLY)); then
        log "=== firmwares for $PRODUCT ==="
        "$JQ" -r '.firmwares[] | "\(.version)\t\(.buildid)\t\(.releasedate // "")"' <<<"$API_JSON" \
            | sort -V | column -t -s $'\t'
        exit 0
    fi

    # 正常模式自动检测：无 -i/-b/--url 时用设备当前版本
    if [[ -z "$SELECTION" && -z "$DIRECT_URL" && -n "$VERSION" ]]; then
        SELECTION="$VERSION"
        log "No version argument; using connected device version: $VERSION ($BUILD)"
    fi

    if [[ -z "$SELECTION" && -z "$DIRECT_URL" ]]; then
        error "no version/build specified" >&2
        error "usage: $0 [build|boot] <version|build> [options]" >&2
        error "       $0 --list    # list available firmwares" >&2
        exit 1
    fi

    if [[ -n "$DIRECT_URL" ]]; then
        IPSW_URL="$DIRECT_URL"
        BUILD="${SELECTION:-custom}"
        VERSION="unknown"
    elif [[ -z "${IPSW_URL:-}" ]]; then
        MATCH="$("$JQ" -cer --arg selection "$SELECTION" '
            [.firmwares[] | select(.buildid == $selection or .version == $selection)][0]
            // empty
        ' <<<"$API_JSON")" || {
            error "no IPSW match for $PRODUCT selection $SELECTION" >&2
            exit 1
        }
        IPSW_URL="$("$JQ" -r '.url' <<<"$MATCH")"
        BUILD="$("$JQ" -r '.buildid' <<<"$MATCH")"
        VERSION="$("$JQ" -r '.version' <<<"$MATCH")"
    fi

    [[ "$IPSW_URL" =~ ^https?:// ]] || {
        warn "invalid IPSW URL" >&2
        exit 1
    }

    CACHE="$NR_CACHE/$PRODUCT-$BUILD"
    MANIFEST="$CACHE/BuildManifest.plist"
    mkdir -p "$CACHE"
    if [[ ! -s "$MANIFEST" ]]; then
        (
            cd "$CACHE"
            "$PZB" -g BuildManifest.plist "$IPSW_URL"
        )
    fi

    MANIFEST_INFO="$(python3 "$NR_PATCH/parse_manifest.py" "$MANIFEST" "$MODEL")"

    manifest_path() {
        awk -F= -v key="$1" '$1 == key { print substr($0, length(key) + 2); exit }' \
            <<<"$MANIFEST_INFO"
    }

    MANIFEST_BUILD="$(manifest_path ManifestBuild)"
    if [[ "$VERSION" != "unknown" && -n "$MANIFEST_BUILD" && "$MANIFEST_BUILD" != "$BUILD" ]]; then
        log "BuildManifest build $MANIFEST_BUILD does not match selected build $BUILD" >&2
        exit 1
    fi
    [[ -n "$MANIFEST_BUILD" ]] && BUILD="$MANIFEST_BUILD"

    HAS_IBSS=0
    HAS_SPTM=0
    HAS_TXM=0
    [[ -n "$(manifest_path iBSS)" ]] && HAS_IBSS=1
    [[ -n "$(manifest_path SPTM)" ]] && HAS_SPTM=1
    [[ -n "$(manifest_path TXM)" ]] && HAS_TXM=1

    # Resolve auto kpf-set from Manifest + iOS major.
    # iOS 17/18/26 → Leeksov finder (ios18); 27+/TXM → ios27 (+ launch_constraints).
    # Note: the old ios26 byte-offset table does not match j210/23F84 — do not auto-select it.
    resolve_kpf_set() {
        local ver="$1" has_txm="$2"
        local major=""
        if [[ "$ver" =~ ^([0-9]+) ]]; then
            major="${BASH_REMATCH[1]}"
        fi
        if ((has_txm)) || [[ -n "$major" && "$major" -ge 27 ]]; then
            echo "ios27"
        else
            echo "ios18"
        fi
    }

    if [[ "$KPF_SET" == "auto" ]]; then
        KPF_SET="$(resolve_kpf_set "$VERSION" "$HAS_TXM")"
        log "kpf-set auto → $KPF_SET (iOS $VERSION, TXM=$HAS_TXM)"
    fi

    log "iOS:      $VERSION ($BUILD)"
    log "IPSW:     $IPSW_URL"
    log "kernel:   $KERNEL_MODE (kpf-set=$KPF_SET)"
    log "chain:    iBSS_in_ipsw=$HAS_IBSS use-ibss=$USE_IBSS SPTM=$HAS_SPTM TXM=$HAS_TXM with-fw=$WITH_FW"
    if ((HAS_SPTM || HAS_TXM)); then
        log "note:     SPTM/TXM present in Manifest → will patch (typical iOS 27-class on A12/A13)"
    else
        log "note:     no SPTM/TXM in Manifest (typical iOS 17/18/26 on A12/A13) — skip those layers"
    fi
    log "patches:  iBoot always; kernel=$KERNEL_MODE/$KPF_SET (Leeksov)"

    if ((DRY_RUN)); then
        printf 'validated manifest members:\n'
        sed '/^ManifestBuild=/d;s/^/  /;s/=/:\ /' <<<"$MANIFEST_INFO" | sort
        exit 0
    fi

    IM4M="${IM4M_OVERRIDE:-$NR_RESOURCES/im4m/IM4M_$CPID}"
    [[ -f "$IM4M" ]] || {
        error "missing IM4M ticket: $IM4M" >&2
        error "Provide one with --im4m /path/to/IM4M (or APTicket.der)." >&2
        exit 1
    }
    [[ -f "$ROOT/resources/sshtars/ssh64e.tar.gz" ]] || {
        error "missing SSH payload: $ROOT/resources/sshtars/ssh64e.tar.gz" >&2
        exit 1
    }
    [[ -f "$NR_RESOURCES/sshtarlist.txt" ]] || {
        error "missing trustcache append list: $NR_RESOURCES/sshtarlist.txt" >&2
        exit 1
    }

    fetch_member() {
        local member="$1"
        local destination="$CACHE/$(basename "$member")"
        [[ -s "$destination" ]] || (
            cd "$CACHE"
            "$PZB" -g "$member" "$IPSW_URL"
        )
        [[ -s "$destination" ]] || {
            error "pzb did not produce $(basename "$member")" >&2
            exit 1
        }
        printf '%s\n' "$destination"
    }

    for key in iBEC; do
        fetch_member "$(manifest_path "$key")"
    done

    if ((USE_IBSS)); then
        ((HAS_IBSS)) || { error "--use-ibss requested but IPSW has no iBSS" >&2; exit 1; }
        fetch_member "$(manifest_path iBSS)" 
    fi

    if [[ "$iboot_only" == '0' ]]; then
        for key in iBEC DeviceTree KernelCache RestoreRamDisk RestoreTrustCache; do
            fetch_member "$(manifest_path "$key")" 
        done

        ((HAS_SPTM)) && fetch_member "$(manifest_path SPTM)" 
        ((HAS_TXM)) && fetch_member "$(manifest_path TXM)" 
        if ((WITH_FW)); then
            for key in AOP ANE AVE ISP GFX SIO; do
                [[ -n "$(manifest_path "$key")" ]] || {
                    error "BuildManifest missing $key (required by --with-fw)" >&2
                    exit 1
                }
                fetch_member "$(manifest_path "$key")" 
            done
            # PMP is A13-only; do not fail the build on A12.
            if [[ -n "$(manifest_path PMP)" ]]; then
                fetch_member "$(manifest_path PMP)" 
            fi
        fi
        # Always stage RestoreSEP when present — boot.sh loads it via rsepfirmware.
        if [[ -n "$(manifest_path RestoreSEP)" ]]; then
            fetch_member "$(manifest_path RestoreSEP)" 
        elif ((LIVE_DATA)); then
            error "selected IPSW has no RestoreSEP component" >&2
            exit 1
        fi
    fi

    WORK="$NR_WORK/$PRODUCT-$BUILD"
    OUT="$NR_WORK/out-$PRODUCT-$BUILD"
    BOOTCHAIN_NAME="${ECID}-${PRODUCT}-${VERSION}"
    BOOTCHAIN="$ROOT/sshramdisk/$BOOTCHAIN_NAME"
    WORK_DIR="$BOOTCHAIN"
    rm -rf "$WORK" "$OUT" "$BOOTCHAIN"
    mkdir -p "$WORK" "$OUT" "$BOOTCHAIN" "$NR_WORK/sshtar"

        # 拷贝需要的 im4p 到 WORK 目录
    for key in iBEC; do
        cp "$CACHE/$(basename "$(manifest_path "$key")")" "$WORK/$key.im4p"
    done
    if ((USE_IBSS)); then
        cp "$CACHE/$(basename "$(manifest_path iBSS)")" "$WORK/iBSS.im4p"
    fi
    if [[ "$iboot_only" == '0' ]]; then
        for key in DeviceTree KernelCache RestoreRamDisk RestoreTrustCache; do
            cp "$CACHE/$(basename "$(manifest_path "$key")")" "$WORK/$key.im4p"
        done
        ((HAS_SPTM)) && cp "$CACHE/$(basename "$(manifest_path SPTM)")" "$WORK/SPTM.im4p"
        ((HAS_TXM)) && cp "$CACHE/$(basename "$(manifest_path TXM)")" "$WORK/TXM.im4p"
        if ((WITH_FW)); then
            for key in PMP AOP ANE AVE ISP GFX SIO; do
                [[ -n "$(manifest_path "$key")" ]] || continue
                cp "$CACHE/$(basename "$(manifest_path "$key")")" "$WORK/$key.im4p"
            done
        fi
        if [[ -n "$(manifest_path RestoreSEP)" ]]; then
            cp "$CACHE/$(basename "$(manifest_path RestoreSEP)")" "$WORK/RestoreSEP.im4p"
        fi
    fi

    # --- 统一解密与打补丁 ---
    decrypt_im4p "$WORK/iBEC.im4p" "$WORK/iBEC.raw" "iBEC"
    python3 "$NR_PATCH/iboot_patchfinder.py" "$WORK/iBEC.raw" "$OUT/iBEC.patched.raw" --mode ibec
    python3 "$NR_PATCH/finalize_iboot.py" \
        --stock "$WORK/iBEC.raw" \
        --input "$OUT/iBEC.patched.raw" \
        --output "$OUT/iBoot.patched.bin" \
        --board "$MODEL"

    if ((USE_IBSS)); then
        decrypt_im4p "$WORK/iBSS.im4p" "$WORK/iBSS.raw" "iBSS"
        python3 "$NR_PATCH/iboot_patchfinder.py" "$WORK/iBSS.raw" "$OUT/iBSS.patched.raw" --mode ibss
        python3 "$NR_PATCH/finalize_iboot.py" \
            --stock "$WORK/iBSS.raw" \
            --input "$OUT/iBSS.patched.raw" \
            --output "$BOOTCHAIN/iBSS.patched.bin" \
            --board "$MODEL" \
            || cp "$OUT/iBSS.patched.raw" "$BOOTCHAIN/iBSS.patched.bin"
        printf '1\n' > "$BOOTCHAIN/use-ibss"
        
        # Typed IMG4 for Recovery-stage iBEC handoff
        "$IMG4" -i "$OUT/iBoot.patched.bin" -o "$BOOTCHAIN/iBEC.patched.img4" -A -T ibec -M "$IM4M"
        log "wrapped iBEC.patched.img4 for iBSS→iBEC handoff"
    fi

    # ===== 关键：如果是 iboot-only 模式，到此直接结束 build =====
    if [[ "$iboot_only" == '1' ]]; then
        
        cp "$OUT/iBoot.patched.bin" "$NR_WORK/iBoot.patched.bin"
        if [[ -f "$BOOTCHAIN/iBSS.patched.bin" ]]; then
            cp "$BOOTCHAIN/iBSS.patched.bin" "$NR_WORK/iBSS.patched.bin"
        fi
        if [[ -f "$BOOTCHAIN/iBEC.patched.img4" ]]; then
            cp "$BOOTCHAIN/iBEC.patched.img4" "$NR_WORK/iBEC.patched.img4"
        fi
        if [[ -f "$BOOTCHAIN/use-ibss" ]]; then
            cp "$BOOTCHAIN/use-ibss" "$NR_WORK/use-ibss"
        fi
        
        # 删除本次生成的临时大文件，只保留 iboot_temp
        rm -rf "$WORK" "$OUT" "$BOOTCHAIN"
        
        log "Successfully built iBoot components to $NR_WORK"
        return 0
    fi

    # ===== 以下为完整 Ramdisk 的制作流程 =====
    decrypt_im4p "$WORK/KernelCache.im4p" "$WORK/kernelcache.raw" "KernelCache"
    "$IMG4" -i "$WORK/RestoreRamDisk.im4p" -o "$WORK/ramdisk.dmg"

    if ((HAS_SPTM)); then
        decrypt_im4p "$WORK/SPTM.im4p" "$WORK/SPTM.raw" "SPTM"
        python3 "$NR_PATCH/sptm_patchfinder.py" "$WORK/SPTM.raw" "$OUT/SPTM.patched.raw"
        "$IMG4" -i "$OUT/SPTM.patched.raw" -o "$BOOTCHAIN/sptm.img4" -A -T sptm -M "$IM4M"
        log "patched SPTM"
    fi
    if ((HAS_TXM)); then
        decrypt_im4p "$WORK/TXM.im4p" "$WORK/TXM.raw" "TXM"
        python3 "$NR_PATCH/txm_patchfinder.py" "$WORK/TXM.raw" "$OUT/TXM.patched.raw"
        "$IMG4" -i "$OUT/TXM.patched.raw" -o "$BOOTCHAIN/txm.img4" -A -T trst -M "$IM4M" \
            || "$IMG4" -i "$OUT/TXM.patched.raw" -o "$BOOTCHAIN/txm.img4" -A -M "$IM4M"
        log "patched TXM"
    fi

    # --- Expand stock RestoreRamDisk, inject SSH ---
    nr_expand_inject_ramdisk \
        "$WORK/ramdisk.dmg" \
        "$ROOT/resources/sshtars/ssh64e.tar.gz" \
        /tmp/NewRamdiskRD \
        "$GTAR"
    "$IMG4" -i "$WORK/RestoreTrustCache.im4p" -o "$NR_WORK/trustcache.bin"
    rm -rf "$NR_WORK/sshtar"
    mkdir -p "$NR_WORK/sshtar"
    "$GTAR" -x --no-overwrite-dir -f "$ROOT/resources/sshtars/ssh64e.tar.gz" -C "$NR_WORK/sshtar"
    (
        cd "$ROOT"
        sleep 3
        "$TC" append work/trustcache.bin $(<"./resources/sshtarlist.txt")
    )
    cp "$NR_WORK/trustcache.bin" "$WORK/trustcache.bin"
    log "built trustcache via RestoreTrustCache + append"

    "$IMG4" -i "$WORK/trustcache.bin" -o "$BOOTCHAIN/trustcache.img4" -A -T rtsc -M "$IM4M"
    "$IMG4" -i "$WORK/ramdisk.dmg" -o "$BOOTCHAIN/ramdisk.img4" -A -T rdsk -M "$IM4M"
    "$IMG4" -i "$WORK/DeviceTree.im4p" -o "$BOOTCHAIN/devicetree.img4" -T rdtr -M "$IM4M"
    
    if ((WITH_FW)); then
        for component in PMP AOP ANE AVE ISP GFX SIO; do
            [[ -f "$WORK/$component.im4p" ]] || continue
            "$IMG4" -i "$WORK/$component.im4p" -o "$BOOTCHAIN/$component.img4" -M "$IM4M"
        done
        printf '1\n' > "$BOOTCHAIN/with-fw.enabled"
    fi

    wrap_kernel() {
        local raw_path="$1"
        local output_path="$2"
        python3 "$NR_PATCH/wrap_kernel.py" \
            "$raw_path" "$WORK/KernelCache.im4p" "$output_path" "$IM4M"
    }

    wrap_kernel "$WORK/kernelcache.raw" "$BOOTCHAIN/kernelcache.img4.stock"
    python3 "$NR_PATCH/apply_kernel_patches.py" \
        "$WORK/kernelcache.raw" \
        --output "$OUT/kernelcache.patched.raw" \
        --kpf-set "$KPF_SET" \
        --allow-missing
    wrap_kernel "$OUT/kernelcache.patched.raw" "$BOOTCHAIN/kernelcache.img4.patched"

    if [[ "$KERNEL_MODE" == "patched" ]]; then
        cp "$BOOTCHAIN/kernelcache.img4.patched" "$BOOTCHAIN/kernelcache.img4"
    else
        cp "$BOOTCHAIN/kernelcache.img4.stock" "$BOOTCHAIN/kernelcache.img4"
    fi
    printf '%s\n' "$KERNEL_MODE" > "$BOOTCHAIN/kernel.mode"
    printf '%s\n' "$KPF_SET" > "$BOOTCHAIN/kpf.set"
    cp "$OUT/iBoot.patched.bin" "$BOOTCHAIN/iBoot.patched.bin"
    
    {
        echo "product=$PRODUCT"
        echo "model=$MODEL"
        echo "cpid=$CPID"
        echo "chip=$CHIP"
        echo "version=$VERSION"
        echo "build=$BUILD"
        echo "ibss=$USE_IBSS"
        echo "sptm=$HAS_SPTM"
        echo "txm=$HAS_TXM"
        echo "kernel=$KERNEL_MODE"
        echo "kpf_set=$KPF_SET"
        echo "with_fw=$WITH_FW"
        echo "packaging=img4-with-im4m"
        echo "trustcache=restore-append"
        echo "source=new_ramdisk"
        echo "nr_version=$NR_VERSION"
        echo "bootchain_name=$BOOTCHAIN_NAME"
        echo "ecid=$ECID"
    } > "$BOOTCHAIN/chain.info"

    if [[ -f "$WORK/RestoreSEP.im4p" ]]; then
        "$IMG4" -i "$WORK/RestoreSEP.im4p" -o "$BOOTCHAIN/sep-firmware.img4" -M "$IM4M"
        log "staged RestoreSEP → sep-firmware.img4 (boot.sh uses rsepfirmware)"
    fi
    if ((LIVE_DATA)); then
        printf '%s\n' '1' > "$BOOTCHAIN/live-data.enabled"
    fi

    PREFLIGHT=(
        python3 "$NR_PATCH/preflight.py"
        --bootchain "$BOOTCHAIN"
        --stock-iboot "$WORK/iBEC.raw"
        --expected-board "$MODEL"
        --expected-build "$BUILD"
        --kernel-mode "$KERNEL_MODE"
    )
    if [[ "$KERNEL_MODE" == "stock" ]]; then
        PREFLIGHT+=(--stock-kernel "$WORK/KernelCache.im4p")
    else
        PREFLIGHT+=(--stock-kernel "$WORK/KernelCache.im4p" --allow-patched-kernel)
    fi
    "${PREFLIGHT[@]}"
    log
    log "Built: sshramdisk/${ECID}-${PRODUCT}-${VERSION}/"
}

# ===== load_ramdisk() =====
load_ramdisk() {
    if [[ "$iboot_only" == '1' ]]; then
        log "Booting iBEC (includes iBSS if specified)..."
    else
        log "Booting: $BOOTCHAIN_NAME"
        log "new_ramdisk $NR_VERSION"
        log "boot-args (setenvnp): $BOOTARGS"
    fi
    if [[ $WITH_FW -eq 1 ]]; then
        log "USB firmwares: enabled"
    else
        log "USB firmwares: disabled"
    fi
    
    if ((WITH_FW == 0)); then
        warn "warning: bootchain has no with-fw — normal USB may fail after iBoot;" >&2
    fi

    DEVICE_INFO="$(with_timeout 8 "$IRECOVERY" -q 2>/dev/null || true)"
    PWND="$(awk -F': ' '$1 == "PWND" { print $2; exit }' <<<"$DEVICE_INFO")"
    MODE="$(awk -F': ' '$1 == "MODE" { print $2; exit }' <<<"$DEVICE_INFO")"
    [[ "$MODE" == "DFU" && "$PWND" == "usbliter8" ]] || {
        log "need pwned DFU (PWND: usbliter8); MODE=${MODE:-?} PWND=${PWND:-?}" >&2
        exit 1
    }

    sleep 2

    if [[ -f "$BOOTCHAIN/iBSS.patched.bin" && -f "$BOOTCHAIN/use-ibss" ]]; then
        # usbliter8ra1n / spironolactone Option B:
        #   ctl boot iBSS → irecovery iBEC → go → Recovery payloads
        log "Sending iBSS → iBEC (Option B; usbliter8ctl)..."
        if [[ -n "${USBLITER8CTL:-}" && -f "$USBLITER8CTL" ]]; then
            python3 "$USBLITER8CTL" boot "$BOOTCHAIN/iBSS.patched.bin" || true
        else
            "$USBLITER8_BOOT" "$BOOTCHAIN/iBSS.patched.bin"
        fi
        sleep 4
        log "Sending iBEC..."
        if [[ -f "$BOOTCHAIN/iBEC.patched.img4" ]]; then
            irecv -f "$BOOTCHAIN/iBEC.patched.img4"
        else
            irecv -f "$BOOTCHAIN/iBoot.patched.bin"
        fi
        irecv -c go || true
        sleep 3
        wait_recovery
    else
        log "Sending iBEC (direct, no iBSS)..."
        if [[ -n "${USBLITER8CTL:-}" && -f "$USBLITER8CTL" ]]; then
            boot_via_usbliter8ctl "$BOOTCHAIN/iBoot.patched.bin"
        else
            "$USBLITER8_BOOT" "$BOOTCHAIN/iBoot.patched.bin"
        fi
        log "Boot triggered — waiting for normal USB Recovery (not just DCSD serial)…"
        sleep 5
        wait_recovery
    fi
    if [[ "$iboot_only" == '1' ]]; then
        log "Successfully sent iBoot components."
        # 用完直接把临时文件夹一删，干干净净
        rm -rf "$BOOTCHAIN"
    else

        if [[ -f "$BOOTCHAIN/sptm.img4" ]]; then
            log "Sending patched SPTM..."
            irecv -f "$BOOTCHAIN/sptm.img4"
            irecv -c firmware
        fi
        if [[ -f "$BOOTCHAIN/txm.img4" ]]; then
            log "Sending patched TXM..."
            irecv -f "$BOOTCHAIN/txm.img4"
            irecv -c firmware
        fi

        if ((SEP < 0)); then
            if [[ -f "$BOOTCHAIN/sep-firmware.img4" ]]; then
                SEP=1
            else
                SEP=0
            fi
        fi
        if ((SEP)); then
            [[ -f "$BOOTCHAIN/sep-firmware.img4" ]] || {
                log "missing sep-firmware.img4 (rebuild — RestoreSEP is staged by default)" >&2
                exit 1
            }
            log "Sending RestoreSEP (rsepfirmware)..."
            irecv -f "$BOOTCHAIN/sep-firmware.img4"
            # RestoreSEP must be loaded with rsepfirmware (not sepfirmware) so
            # AppleSEPManager can see the rsepfirmware DT property / Ready path.
            irecv -c rsepfirmware
        fi

        # Direct iBEC / exploit.sh: firmwares before DT. Option B (use-ibss): after ramdisk.
        if ((WITH_FW)) && [[ ! -f "$BOOTCHAIN/use-ibss" ]]; then
            # PMP first when present (A13). A12 chains simply skip missing PMP.img4.
            for fw in PMP AOP ANE AVE ISP GFX SIO; do
                if [[ -f "$BOOTCHAIN/$fw.img4" ]]; then
                    log "Sending $fw..."
                    irecv -f "$BOOTCHAIN/$fw.img4"
                    irecv -c firmware
                fi
            done
        fi

        log "Sending DeviceTree..."
        irecv -f "$BOOTCHAIN/devicetree.img4"
        irecv -c devicetree

        # Option B / spiro.sh: trustcache → ramdisk → [fw] → kernel/bootx
        log "Sending trustcache..."
        irecv -f "$BOOTCHAIN/trustcache.img4"
        irecv -c firmware

        log "Sending ramdisk..."
        irecv -f "$BOOTCHAIN/ramdisk.img4"
        sleep 2
        irecv -c ramdisk

        if ((WITH_FW)) && [[ -f "$BOOTCHAIN/use-ibss" ]]; then
            for fw in PMP AOP ANE AVE ISP GFX SIO; do
                if [[ -f "$BOOTCHAIN/$fw.img4" ]]; then
                    log "Sending $fw..."
                    irecv -f "$BOOTCHAIN/$fw.img4"
                    irecv -c firmware
                fi
            done
        fi

        log "Sending kernel..."
        irecv -f "$BOOTCHAIN/kernelcache.img4"

        # Critical for on-screen verbose: setenvnp immediately before bootx
        # (baked-in iBEC args alone were not enough on this path).
        log "Setting boot-args via setenvnp: $BOOTARGS"
        irecv -c "setenvnp boot-args $BOOTARGS" \
            || irecv -c "setenv boot-args $BOOTARGS" \
            || log "warning: setenvnp/setenv failed — verbose may not appear" >&2

        log "bootx..."
        irecv -c bootx

        log
        log "Expect: teal (and ICH logo if setpicture worked), then verbose text on LCD."
        log "DCSD serial is optional (serial=3); normal USB is enough for SSH."
        log "If the screen stayed blank last time, try:  ./boot.sh --no-logo"
        log "SSH when up:  iproxy 2222 22 → ssh root@localhost -p 2222  (alpine)"
        log "            then: mount_ich   # mounts all filesystems"
    fi
}

# ===== 主逻辑 =====
if [[ "$action" == "boot" ]]; then
    if [[ "$iboot_only" == '1' ]]; then
        BOOTCHAIN="$NR_WORK"
        if [[ ! -f "$BOOTCHAIN/iBoot.patched.bin" ]]; then
            error "iBoot.patched.bin not found in $BOOTCHAIN. Run build with --iboot-only first."
            exit 1
        fi
        log "Using iBoot components from: $BOOTCHAIN"
    else
        # 先确认 pwned DFU（load_ramdisk 会再查，但这里先查方便拿 ECID）
        DEVICE_INFO="$(with_timeout 8 "$IRECOVERY" -q 2>/dev/null || true)"
        _boot_pwnd="$(awk -F': ' '$1 == "PWND" { print $2; exit }' <<<"$DEVICE_INFO")"
        _boot_mode="$(awk -F': ' '$1 == "MODE" { print $2; exit }' <<<"$DEVICE_INFO")"
        if [[ "$_boot_mode" != "DFU" || "$_boot_pwnd" != "usbliter8" ]]; then
            error "boot requires pwned DFU (PWND: usbliter8); MODE=${_boot_mode:-?} PWND=${_boot_pwnd:-?}"
            error "Put device into pwned DFU via usbliter8, then retry:"
            error "  $0 boot ${SELECTION:-<version>}"
            exit 1
        fi

        target_ecid="$(get_ecid || true)"
        if [[ -z "$target_ecid" ]]; then
            error "Cannot detect ECID from pwned DFU device"
            exit 1
        fi
        log "ECID: $target_ecid"

        # 按 ECID 匹配目录，可选 version 精确过滤
        shopt -s nullglob
        if [[ -n "$SELECTION" ]]; then
            _cands=("$ROOT/sshramdisk/${target_ecid}-"*"-${SELECTION}")
        else
            _cands=("$ROOT/sshramdisk/${target_ecid}-"*)
        fi
        shopt -u nullglob

        _dirs=()
        if (( ${#_cands[@]} > 0 )); then
            for _c in "${_cands[@]}"; do
                [[ -d "$_c" ]] && _dirs+=("$_c")
            done
        fi

        if [[ ${#_dirs[@]} -eq 0 ]]; then
            error "No bootchain for ECID $target_ecid${SELECTION:+ version $SELECTION}"
            if [[ -d "$ROOT/sshramdisk" ]] && compgen -G "$ROOT/sshramdisk/*" >/dev/null; then
                error "Available bootchains under $ROOT/sshramdisk:"
                ls -1 "$ROOT/sshramdisk" | sed 's/^/    /' >&2
            fi
            error "Build first: $0 ${SELECTION:-<version>}"
            exit 1
        elif [[ ${#_dirs[@]} -eq 1 ]]; then
            BOOTCHAIN="${_dirs[0]}"
            BOOTCHAIN_NAME="$(basename "$BOOTCHAIN")"
            log "Using bootchain: $BOOTCHAIN_NAME"
        else
            error "Multiple bootchains for ECID $target_ecid; specify version:"
            for _d in "${_dirs[@]}"; do
                echo "    $(basename "$_d")" >&2
            done
            error "Usage: $0 boot <version>"
            exit 1
        fi
        if ((WITH_FW < 0)); then
            [[ -f "$BOOTCHAIN/with-fw.enabled" ]] && WITH_FW=1 || WITH_FW=0
        fi
    fi
    load_ramdisk

else
    ((WITH_FW < 0)) && WITH_FW=1
    if [[ -s "$ROOT/sshramdisk/${ECID}-${PRODUCT}-${VERSION}/ramdisk.img4" && "$force_build" != "1" ]]; then
        log "Found cached bootchain, skipping build (use --force to rebuild)"
        BOOTCHAIN_NAME="${ECID}-${PRODUCT}-${VERSION}"
    else
        build_ramdisk
    fi
    [[ "$build_only" == "1" ]] && exit 0
    if [[ "$MODE" == "Normal" ]]; then
        log ""
        log "Build complete: sshramdisk/${ECID}-${PRODUCT}-${VERSION}/"
        log "Device is in Normal mode (no pwned DFU). To boot the ramdisk:"
        log "  1. Put device into pwned DFU via usbliter8"
        log "  2. Run: $0 boot -d $PRODUCT"
        exit 0
    fi
    BOOTCHAIN="$ROOT/sshramdisk/$BOOTCHAIN_NAME"
    if ((WITH_FW < 0)); then
        [[ -f "$BOOTCHAIN/with-fw.enabled" ]] && WITH_FW=1 || WITH_FW=0
    fi
    load_ramdisk
fi