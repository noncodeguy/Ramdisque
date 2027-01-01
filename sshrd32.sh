#!/usr/bin/env bash

# 32-bit SSH Ramdisk Builder & Loader (Auto-Detect Version)

set -euo pipefail
trap 'echo "[x] $LINENO Failed at command: $BASH_COMMAND"' ERR

# ==================== 基础路径与日志 ====================
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEYS="$DIR/resources"
RES="$DIR/"
TAR="$DIR/resources/sshtars"
OUT="$DIR/sshramdisk"
linuxPassword=""
if [[ "$(uname -s)" == "Linux" ]]; then
    for _pwdfile in \
        "$DIR/.appconfig/linuxPassword" \
        "$DIR/../.appconfig/linuxPassword" \
        "$DIR/../../.appconfig/linuxPassword"; do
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

# 检测系统和架构
OS=$(uname -s | tr '[:upper:]' '[:lower:]')
BUNDLES_DIR="$DIR/resources/patch_32"
ARCH=$(uname -m)
bindir="$DIR/bin"

color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

echo_code() { echo "${color_B}    ${1}${color_N}"; }
echo_input() { echo "${color_Y}[Input] ${1}${color_N}"; }
log() { echo "${color_G}[*] ${1}${color_N}"; }
warn() { echo "${color_Y}[WARNING] ${1}${color_N}"; }
error() { echo "${color_R}[ERROR] ${1}${color_N}"; }
fatal() { error "$1"; exit 1; }

file_size() {
    if stat -c%s "$1" >/dev/null 2>&1; then
        stat -c%s "$1"
    else
        stat -f%z "$1"
    fi
}

if [[ "$(uname -s)" == "Darwin" ]]; then
    BIN="$bindir/Darwin"
elif [[ "$(uname -s)" == "Linux" ]]; then
    if [[ "$(uname -m)" == "x86_64" ]]; then
        BIN="$bindir/Linux/x86_64"
    elif [[ "$(uname -m)" == "arm64" ]]; then
        BIN="$bindir/Linux/arm64"
    else
        error "Unsupported CPU architecture! Please use a x86_64 or arm64 CPU to run it."
        exit
    fi
else
    error "Unsupported OS!"
    exit
fi


# ---- bspatch 检测（iPod2,1 需要）----
BSPATCH="$(command -v bspatch 2>/dev/null || true)"
[[ -z "$BSPATCH" && -x "$BIN/bspatch" ]] && BSPATCH="$BIN/bspatch"
[[ -z "$BSPATCH" ]] && warn "bspatch not found. iPod2,1 and early S5L8900 processors' build will fail. Install: brew install bsdiff" && exit

[[ ! -d "$BIN" ]] && { echo -e "\033[31m[Error]\033[0m Cannot find binaries directory: $BIN"; exit 1; }

if [ "$(uname -s)" == "Linux" ]; then
    for _libdir in \
        "$BIN/Linux/x86_64/lib" \
        "$BIN/Linux/arm64/lib"; do
        if [ -d "$_libdir" ]; then
            export LD_LIBRARY_PATH="$_libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
            break
        fi
    done
    unset _libdir
fi

# copy /usr/bin/tar to root-dir/bin/Linux/$(uname -m)/gtar

if [[ "$(uname -s)" == "Linux" ]]; then
    if [[ -z "$(which tar)" ]]; then
        error "Cannot find /usr/bin/tar, Please obtain the source code of *** GNU Tar *** (not bsdtar or any other tars),"
        error "compile the binary, rename it to 'gtar', and place it under bin/Linux/your_arch/gtar."
        exit
    else
        echo "$linuxPassword" | sudo -S cp "$(which tar)" "$BIN/gtar"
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


# ==================== 参数解析与默认值 ====================
action="build"
version=""
build=""
device=""
is_kdfu=0
build_only=1
force_build=0
iboot_only=0
use_proxy=0
checkm8_a5=0

while [[ "$#" -gt 0 ]]; do
    case $1 in
        boot)         action="boot" ;;
        --kdfu)       is_kdfu=1 ;;
        --boot)       build_only=0 ;;
        --force)      force_build=1 ;;
        --iboot)      iboot_only=1 ;;
        --proxy)      use_proxy=1 ;;
        --c8a5)       checkm8_a5=1 ;;
        -*)           echo "Unknown option: $1" >&2; exit 1 ;;
        *)
            if [[ -z "$version" ]]; then
                version="$1"
            else
                echo "Unexpected argument: $1" >&2
                exit 1
            fi
            ;;
    esac
    shift
done

if [[ "$use_proxy" == '1' ]]; then
    proxy="https://gh-proxy.org/raw.githubusercontent.com"
else
    proxy="https://raw.githubusercontent.com"
fi

# ===== boot 模式专用：从 sshramdisk 目录推断 workdir =====
WORK_FROM_CANDIDATE=""
if [[ "$action" == "boot" ]]; then
    # 先尝试从当前连接的设备获取 version / device
    if [[ -z "$version" ]] && "$BIN/ideviceinfo" -k ProductVersion >/dev/null 2>&1; then
        version=$("$BIN/ideviceinfo" -k ProductVersion)
        device=$("$BIN/ideviceinfo" -k ProductType)
        log "boot: detected connected device: $device on iOS $version"
    fi

    candidate=""
    if [[ -n "$version" ]]; then
        candidate=$(ls -dt "$OUT"/*"-${version}" 2>/dev/null | head -1)
    fi
    if [[ -z "$candidate" ]]; then
        error "Cannot determine which ramdisk to boot under $OUT."
        error "Connect the device in normal mode, or pass <version>: ./sshrd32 boot <version>"
        exit 1
    fi
    [[ -d "$candidate" ]] || \
        error "No ramdisk found under $OUT matching version $version. Build first."

    base=$(basename "$candidate")
    log "boot: auto-selected workdir -> $base"

    # 目录格式: ECID-device-version（三段均不含 '-'）
    ecid_from_dir="${base%%-*}"
    rest_after_ecid="${base#*-}"
    version_from_dir="${rest_after_ecid##*-}"
    device_from_dir="${rest_after_ecid%-*}"

    # 自动填充 device 和 version
    device="$device_from_dir"
    [[ -z "$version" ]] && version="$version_from_dir"
    ECID="$ecid_from_dir"
    WORK_FROM_CANDIDATE="$candidate"
fi
# ===== 推断块结束 =====

# ==================== 自动检测设备信息 ====================
if [[ -z "$WORK_FROM_CANDIDATE" && ( -z "$device" || -z "$version" || -z "$build" ) ]]; then
    # 尝试正常模式
    if "$BIN/ideviceinfo" -k ProductType >/dev/null 2>&1; then
        device=$("$BIN/ideviceinfo" -k ProductType)
        [[ -z "$version" ]] && version=$("$BIN/ideviceinfo" -k ProductVersion)
        [[ -z "$build" ]] && build=$("$BIN/ideviceinfo" -k BuildVersion)
        log "Device info: $device | iOS $version ($build)"
    else
        # 尝试从 DFU/Recovery 读取机型
        device=$("$BIN/irecovery" -q 2>/dev/null | grep "PRODUCT" | awk '{print $2}' | tr -d '[:space:]' || true)
        if [[ -n "$device" ]]; then
            if [[ "$action" == "build" && -z "$version" ]]; then
                error "Device is in Recovery/DFU mode.\nPlease specify the version: ./sshrd32 <version>"
            elif [[ "$action" == "boot" && -z "$version" ]]; then
                error "Cannot detect iOS version in DFU mode. Please specify: ./sshrd32 boot <version>"
            fi
        else
            error "No device detected. Please connect the device or specify the version."
        fi
    fi
fi

# ==================== 硬件代号与芯片判定 ====================
case $device in
    # === S5L8900 系列 (proc=1) ===
    iPhone1,1) model="m68ap"; proc="1" ;;
    iPhone1,2) model="n82ap"; proc="1" ;;
    iPod1,1)   model="n45ap"; proc="1" ;;

    # === S5L8720 / 8920 / 8922 / A4 系列 (proc=4) ===
    iPhone2,1) model="n88ap"; proc="4" ;;   
    iPhone3,1) model="n90ap"; proc="4" ;;
    iPhone3,2) model="n90bap"; proc="4" ;;
    iPhone3,3) model="n92ap"; proc="4" ;; 
    iPod2,1)  model="n72ap"; proc="4" ;;
    iPod3,1)  model="n18ap"; proc="4" ;;
    iPod4,1)  model="n81ap"; proc="4" ;;
    iPad1,1)  model="k48ap"; proc="4" ;;

    # === A5 / A5X 系列 (proc=5) ===
    iPad2,1) model="k93ap";  proc="5" ;;
    iPad2,2) model="k94ap";  proc="5" ;;
    iPad2,3) model="k95ap";  proc="5" ;;
    iPad2,4) model="k93aap"; proc="5" ;;
    iPad2,5) model="p105ap"; proc="5" ;;   
    iPad2,6) model="p106ap"; proc="5" ;;   
    iPad2,7) model="p107ap"; proc="5" ;;   
    iPad3,1) model="j1ap";   proc="5" ;;
    iPad3,2) model="j2ap";   proc="5" ;;
    iPad3,3) model="j2aap";  proc="5" ;;
    iPhone4,1) model="n94ap"; proc="4" ;;  
    iPod5,1) model="n78ap";  proc="5" ;;

    # === A6 / A6X 系列 (proc=6) ===
    iPhone5,1) model="n41ap"; proc="6" ;;
    iPhone5,2) model="n42ap"; proc="6" ;;
    iPhone5,3) model="n48ap"; proc="6" ;;
    iPhone5,4) model="n49ap"; proc="6" ;;
    iPad3,4)   model="p101ap"; proc="6" ;;
    iPad3,5)   model="p102ap"; proc="6" ;;
    iPad3,6)   model="p103ap"; proc="6" ;;

    *) error "Device $device is not supported." ;;
esac

# ==================== ECID 获取 ====================
# 正常模式：ideviceinfo -k UniqueChipID，输出已是 10 进制
ecid_from_idevice() {
    "$BIN/ideviceinfo" -k UniqueChipID 2>/dev/null | tr -d '[:space:]'
}

ecid_from_irecovery() {
    local out raw
    out=$("$BIN/irecovery" -q 2>/dev/null) || return 1
    [[ -z "$out" ]] && return 1

    # 方案1：括号里的十进制 —— ECID: 0x... (982843122957)  ← 你的格式，优先用
    raw=$(printf '%s\n' "$out" \
        | grep -oE 'ECID:[^(]*\([0-9]+\)' \
        | grep -oE '\([0-9]+\)' \
        | head -1 \
        | tr -d '()')
    if [[ -n "$raw" && "$raw" =~ ^[0-9]+$ ]]; then
        printf '%s\n' "$raw"
        return 0
    fi

    # 方案2：0x 十六进制 —— ECID: 0x...  或  ECID:0x...
    # 去掉所有空格以兼容带空格和不带空格两种写法
    raw=$(printf '%s\n' "$out" \
        | tr -d ' ' \
        | grep -oE 'ECID:0[xX][0-9a-fA-F]+' \
        | sed 's/^ECID://' \
        | head -1)
    if [[ -n "$raw" ]]; then
        printf '%d\n' "$raw" 2>/dev/null && return 0
    fi

    # 方案3：裸十六进制 —— ECID:000003293C113D76
    raw=$(printf '%s\n' "$out" \
        | tr -d ' ' \
        | grep -oE 'ECID:[0-9a-fA-F]+' \
        | sed 's/^ECID://' \
        | head -1)
    if [[ -n "$raw" && "$raw" =~ ^[0-9a-fA-F]+$ ]]; then
        printf '%d\n' "0x$raw" 2>/dev/null && return 0
    fi

    return 1
}

get_ecid() {
    local e
    e=$(ecid_from_idevice) || true
    [[ -n "$e" ]] && { printf '%s\n' "$e"; return 0; }
    e=$(ecid_from_irecovery) || true
    [[ -n "$e" ]] && { printf '%s\n' "$e"; return 0; }
    return 1
}

# ==================== 缓存路径定义 ====================
if [[ -n "$WORK_FROM_CANDIDATE" ]]; then
    # boot 模式：直接用推断出的目录
    WORK="$WORK_FROM_CANDIDATE"
else
    # build 模式：获取 ECID 拼目录
    if [[ -z "${ECID:-}" ]]; then
        ECID="$(get_ecid || true)"
    fi
    if [[ -z "${ECID:-}" ]]; then
        warn "Cannot detect ECID (device not connected in normal/DFU/Recovery mode?). Using 'unknown'."
        ECID="unknown"
    fi
    WORK="$OUT/${ECID}-${device}-${version}"
fi
log "Work directory: $WORK"

# ==================== 固件密钥获取 ====================
fwkey_get() {
    local device="$1"
    local build="$2"
    local cache_dir="other/fwkey"
    local cache_file="$cache_dir/${device}_${build}.json"
    local base_url="$proxy/LukeZGD/Legacy-iOS-Kit-Keys/033cbc09511de587e1ea4255e26662be543cbb51"
    local url="${base_url}/${device}/${build}/index.html"

    mkdir -p "$cache_dir"

    if [ -s "$cache_file" ] && "$BIN/jq" -e '.keys' "$cache_file" > /dev/null 2>&1; then
        cat "$cache_file"
        return 0
    fi

    log "Fetching firmware keys: ${device} ${build}" >&2
    if ! curl -sL "$url" -o "$cache_file"; then
        rm -f "$cache_file"
        return 1
    fi

    if ! "$BIN/jq" -e '.keys' "$cache_file" > /dev/null 2>&1; then
        rm -f "$cache_file"
        return 1
    fi

    cat "$cache_file"
}

fwkey_ivkey() {
    local json="$1"
    local image="$2"
    local board_prefix="$3"
    local iv key
    
    if [ -n "$board_prefix" ] && [ -n "$json" ]; then
        iv=$(printf '%s' "$json" | "$BIN/jq" -r --arg img "$image" --arg bp "$board_prefix" \
            '.keys[] | select(.image | startswith($img)) | select(.filename | contains($bp)) | .iv' 2>/dev/null | head -1)
        key=$(printf '%s' "$json" | "$BIN/jq" -r --arg img "$image" --arg bp "$board_prefix" \
            '.keys[] | select(.image | startswith($img)) | select(.filename | contains($bp)) | .key' 2>/dev/null | head -1)
    fi
    
    if [ -z "$iv" ] || [ -z "$key" ] || [ "$iv" = "null" ] || [ "$key" = "null" ]; then
        iv=$(printf '%s' "$json" | "$BIN/jq" -r --arg img "$image" '.keys[] | select(.image == $img) | .iv' 2>/dev/null | head -1)
        key=$(printf '%s' "$json" | "$BIN/jq" -r --arg img "$image" '.keys[] | select(.image == $img) | .key' 2>/dev/null | head -1)
    fi
    
    if [ -n "$iv" ] && [ -n "$key" ] && [ "$iv" != "null" ] && [ "$key" != "null" ]; then
        printf '%s %s' "$iv" "$key"
    fi
}

# ===== 跨平台 plist 解析 =====
# macOS: /usr/bin/plutil（系统自带）
# Linux: PlistBuddy（用户自备二进制，放在 $BIN/ 或 PATH 中）
#   - keypath 分隔符差异：plutil 用 '.'，PlistBuddy 用 ':'
#   - 无 python 依赖

_PB_BIN=""

find_plistbuddy() {
    if [[ -n "$_PB_BIN" ]]; then
        printf '%s\n' "$_PB_BIN"
        return 0
    fi
    for c in \
        "$BIN/PlistBuddy" \
        "$BIN/plistbuddy" \
        "$bindir/PlistBuddy" \
        "$bindir/plistbuddy"; do
        if [[ -x "$c" ]]; then
            _PB_BIN="$c"
            printf '%s\n' "$_PB_BIN"
            return 0
        fi
    done
    if command -v PlistBuddy >/dev/null 2>&1; then
        _PB_BIN="$(command -v PlistBuddy)"
        printf '%s\n' "$_PB_BIN"
        return 0
    fi
    if command -v plistbuddy >/dev/null 2>&1; then
        _PB_BIN="$(command -v plistbuddy)"
        printf '%s\n' "$_PB_BIN"
        return 0
    fi
    return 1
}

_require_plistbuddy() {
    if ! find_plistbuddy >/dev/null 2>&1; then
        fatal "PlistBuddy not found. Place a Linux build of PlistBuddy in $BIN/ (or in PATH)"
    fi
}

# 点分隔 keypath → PlistBuddy 冒号路径
# "BuildIdentities.0.Manifest.RestoreRamdisk.Info.Path"
#   → ":BuildIdentities:0:Manifest:RestoreRamdisk:Info:Path"
_to_pb_path() {
    local kp="$1"
    printf ':%s' "${kp//./:}"
}

plist_valid() {
    local file="$1"
    local keypath="${2:-}"
    [[ -s "$file" ]] || return 1
    if [[ "$(uname -s)" == "Darwin" ]]; then
        if [[ -n "$keypath" ]]; then
            /usr/bin/plutil -extract "$keypath" xml1 -o /dev/null "$file" 2>/dev/null
        else
            /usr/bin/plutil -lint "$file" >/dev/null 2>&1
        fi
    else
        _require_plistbuddy
        local pb
        pb="$(find_plistbuddy)"
        if [[ -n "$keypath" ]]; then
            "$pb" -c "Print $(_to_pb_path "$keypath")" "$file" >/dev/null 2>&1
        else
            "$pb" -c "Print" "$file" >/dev/null 2>&1
        fi
    fi
}

plist_extract() {
    local file="$1" keypath="$2"
    if [[ "$(uname -s)" == "Darwin" ]]; then
        /usr/bin/plutil -extract "$keypath" raw -o - "$file" 2>/dev/null
    else
        _require_plistbuddy
        local pb out
        pb="$(find_plistbuddy)"
        out=$("$pb" -c "Print $(_to_pb_path "$keypath")" "$file" 2>/dev/null) || return 1
        # Linux 移植版 PlistBuddy 对 string 值输出带双引号，剥掉首尾各一个
        # （没有引号时 ${out#"..."} / ${out%"..."} 原样返回，无害）
        out="${out#\"}"
        out="${out%\"}"
        printf '%s\n' "$out"
    fi
}

get_irec_field() {
    local key="$1"
    echo "$IREC_OUT" | grep "^${key}:" | cut -d: -f2- | tr -d '[:space:]'
}

checkkdfu() {
    local IREC_OUT
    local srtg
    local ecidcheck
    local mode
    local nonc
    warn "If the log prints 'ERROR: Unable to connect to device', it means your device is NOT in kDFU mode, not connected properly or still in Normal mode."
    IREC_OUT=$("$BIN"/irecovery -q || true)
    if [ -z "$IREC_OUT" ]; then
        error "irecovery returned nothing — device not connected or not in DFU/kDFU mode"
        exit 1
    fi
    srtg=$(echo "$IREC_OUT" | grep '^SRTG:' | cut -d: -f2- | tr -d '[:space:]' || true)
    ecidcheck=$(echo "$IREC_OUT" | grep '^ECID:' | cut -d: -f2- | tr -d '[:space:]' || true)
    mode=$(echo "$IREC_OUT" | grep '^MODE:' | cut -d: -f2- | tr -d '[:space:]' || true)
    nonc=$(echo "$IREC_OUT" | grep '^NONC:' | cut -d: -f2- | tr -d '[:space:]' || true)
    # SRTG 为 "N/A" 或空 → 没有 iBoot 上报的 SRTG（iBSS 已被 pwn）
    # NONC 非空且不是 N/A → iBSS 已加载（普通 DFU 下 BootROM 未必能报 NONC）
    if { [ -z "$srtg" ] || [ "$srtg" = "N/A" ]; } \
        && [ -n "$ecidcheck" ] && [ "$ecidcheck" != "N/A" ] \
        && [ "$mode" = "DFU" ] \
        && [ -n "$nonc" ] && [ "$nonc" != "N/A" ]; then
        log "No SRTG (N/A) + NONC present + MODE=DFU → pwned iBSS active, kDFU confirmed, continuing..."
    else
        error "Not in kDFU (MODE=${mode:-?} SRTG=${srtg:-?} ECID=${ecidcheck:-?} NONC=${nonc:-?})"
        error "It could be a bug or maybe your device is taking a nap, press power button to wake it up!"
        exit 1
    fi
}

patch_ibss() {
    # 为 iPad1,1 iOS 3.2/4.x 生成 pwnediBSS.dfu
    # 用 iPad1,1 最新 build (9B206, iOS 5.1.1) 的 iBSS 来 patch
    local ibss_build="9B206"
    local ibss_url
    ibss_url=$(curl -sL "https://api.ipsw.me/v4/device/$device?type=ipsw" \
        | "$BIN/jq" -r ".firmwares[] | select(.buildid == \"$ibss_build\") | .url")
    [[ -z "$ibss_url" || "$ibss_url" == "null" ]] && error "Cannot get IPSW URL for $device $ibss_build"

    local fw_json
    fw_json=$(fwkey_get "$device" "$ibss_build") || error "Cannot fetch keys for $device $ibss_build"

    log "patch_ibss: downloading iBSS for build $ibss_build"
    "$BIN/pzb" -g "Firmware/dfu/iBSS.$model.RELEASE.dfu" "$ibss_url" < /dev/null \
        || error "pzb iBSS failed"
    local orig="iBSS.$model.RELEASE.dfu"
    [[ -s "$orig" ]] || error "iBSS.$model.RELEASE.dfu not extracted"

    local iv key
    read -r iv key <<< "$(fwkey_ivkey "$fw_json" "iBSS" "$model")"
    [[ -z "$iv" || -z "$key" || "$iv" == "null" || "$key" == "null" ]] && \
        error "No iBSS iv/key for $device $ibss_build"

    log "patch_ibss: decrypting iBSS"
    "$BIN/xpwntool" "$orig" iBSS.dec -iv "$iv" -k "$key" -decrypt < /dev/null
    [[ -s iBSS.dec ]] || error "iBSS.dec empty"

    log "patch_ibss: patching iBSS"
    set +e
    "$BIN/iBoot32Patcher" iBSS.dec pwnediBSS --rsa < /dev/null
    local rc=$?
    set -e
    [[ $rc -ne 0 ]] && warn "iBoot32Patcher rc=$rc (may still have output)"
    [[ -s pwnediBSS ]] || error "iBoot32Patcher produced no pwnediBSS"

    log "patch_ibss: repacking to dfu"
    "$BIN/xpwntool" pwnediBSS pwnediBSS.dfu -t "$orig" < /dev/null
    [[ -s pwnediBSS.dfu ]] || error "pwnediBSS.dfu not generated"
    log "patch_ibss: pwnediBSS.dfu OK ($(file_size pwnediBSS.dfu) bytes)"

    # 清理中间文件
    rm -f "$orig" iBSS.dec pwnediBSS
}

find_patch() {
    local component="$1"
    local bundle_path=""

    if [[ -n "${version:-}" ]]; then
        bundle_path="$BUNDLES_DIR/Down_${device}_${version}_${build}.bundle"
        [[ -d "$bundle_path" ]] || bundle_path=""
    fi

    if [[ -z "$bundle_path" ]]; then
        local cand
        for cand in "$BUNDLES_DIR/Down_${device}_"*"_${build}.bundle"; do
            [[ -d "$cand" ]] && bundle_path="$cand" && break
        done
    fi

    [[ -n "$bundle_path" && -d "$bundle_path" ]] || return 1

    local patch_file=""
    case "$component" in
        iBSS)
            patch_file=$(find "$bundle_path" -maxdepth 1 \
                \( -name "iBSS.${model}.RELEASE.patch" -o -name "iBSS.${model}.patch" \) \
                2>/dev/null | head -1)
            ;;
        kernelcache)
            patch_file=$(find "$bundle_path" -maxdepth 1 \
                \( -name "kernelcache.release.patch" -o -name "kernelcache.patch" \) \
                2>/dev/null | head -1)
            ;;
    esac

    if [[ -n "$patch_file" && -s "$patch_file" ]]; then
        printf '%s\n' "$patch_file"
        return 0
    fi
    return 1
}

device_send_unpacked_ibss() {
    case $proc in
        [56] ) :;;
        * ) return;;
    esac
    local tool_pwned
    patch_ibss
    if [[ $device_pwnd == *"wnder" ]]; then
        log "Sending packed iBSS..."
        "$BIN"/primepwn pwnediBSS.dfu
        tool_pwned=$?
    elif [[ $device_proc == 6 ]]; then
        log "gaster reset"
        "$BIN"/gaster reset
        sleep 1
        log "Sending iBSS..."
        "$BIN"/irecovery -f pwnediBSS.dfu
        tool_pwned=$?
    else
        log "Sending unpacked iBSS..."
        "$BIN"/primepwn pwnediBSS
        tool_pwned=$?
    fi
    rm -f pwnediBSS
    if [[ $tool_pwned != 0 ]]; then
        error "Failed to send iBSS. Your device has likely failed to enter PWNED DFU mode." \
              "* You might need to exit DFU and (re-)enter PWNED DFU mode before retrying."
    fi
    sleep 1
    log "Checking for device"
    idi_output="$($irecovery -q 2>&1)"
    device_pwnd="$(echo "$idi_output" | awk '/^PWND/ {print $2}')"
    if [[ -z $device_pwnd && $idi_output != "ERROR"* ]]; then
        log "Device should now be in pwned iBSS mode."
    elif [[ $device_proc == 5 ]]; then
        error "Device failed to enter pwned iBSS mode." \
              "* If you are using Arduino for checkm8-a5, make sure you are using my (LukeZGD) or synackuk fork of checkm8-a5. Do not use a1exdandy checkm8-a5."
    else
        error "Device failed to enter pwned iBSS mode."
    fi
}

checkrec() {
    log "Waiting for Recovery mode (up to 300s)..."
    n=300; tick=0
    until "$BIN/irecovery" -q 2>/dev/null | grep -q "MODE: Recovery"; do
        sleep 1; n=$((n-1)); tick=$((tick+1))
        (( tick % 30 == 0 )) && log "still waiting... ${tick}s, ${n}s remaining"
        [[ $n -le 0 ]] && error "Timeout: didn't enter Recovery after iBEC (${tick}s)"
    done
    log "Recovery reached after ${tick}s"
}

device_pwnerror() {
    local error_msg=$'* Exit DFU mode first by holding the TOP and HOME buttons for about 10 seconds.'
    if [[ "$(uname -s)" == "Linux" ]]; then
        if [[ $proc == 6 || $proc == 7 ]]; then
            error_msg+=$'\n* Also, success rates for pwning this device are lower on Linux.'
        fi
        error_msg+=$'\n* Pwning using an Intel PC or another Mac or iOS device may be better options if needed.'
        if [[ $device_proc == 6 ]]; then
            error_msg+=$'\n\n* As much as possible, RESTART YOUR DEVICE IN NORMAL MODE AND USE THE JAILBREAK/KDFU METHOD INSTEAD.'
            error_msg+=$'\n* You just need to have OpenSSH (and Dropbear if on iOS 10) installed from Cydia/Melder/Zebra.'
            error_msg+=$'\n    - https://github.com/LukeZGD/Legacy-iOS-Kit/wiki/Restore-32-bit-Device'
        fi
    fi
    error "Failed to enter pwnDFU mode. Please run the script again." "$error_msg"
}

checkpwn() {
    log "Verifying pwned DFU state (up to 10s)..."
    pwn_ok=0
    for verify_i in 1 2 3 4 5 6 7 8 9 10; do
        sleep 1
        if "$BIN/irecovery" -q 2>/dev/null | grep -qi "PWND"; then
            pwn_ok=1
            log "PWND confirmed after ${verify_i}s."
            break
        fi
    done
    log "Checking for device"
    local idi_output="$($irecovery -q)"
    irec_pwned=$(echo "$idi_output" | grep -c "PWND")
    device_pwnd="$(echo "$idi_output" | awk '/^PWND/ {print $2}')"
    if [[ $irec_pwned != 1 && $tool_pwned != 0 ]]; then
        device_pwnerror
    fi
    if [[ -n $device_pwnd ]]; then
        log "Found device in pwned DFU mode."
        print "* Pwned: $device_pwnd"
    else
        device_pwnerror
    fi
}

# ==================== 制作阶段 ====================
build_ramdisk() {
    log "Created work directory: $WORK"
    mkdir -p "$WORK"
    cd "$WORK"

    local PATCH_DIR="$DIR/resources/${device}"
    # 如果没传 build，尝试自动补全
    if [[ -z "$build" ]]; then
        log "Build ID not specified, querying API for iOS $version..."
        build=$(curl -sL "https://api.ipsw.me/v4/device/$device?type=ipsw" 2>/dev/null \
            | "$BIN/jq" -r ".firmwares[] | select(.version == \"$version\") | .buildid" 2>/dev/null \
            | head -1)
        [[ "$build" == "null" ]] && build=""
    fi

    if [[ -z "$build" ]]; then
        # 本地兜底
        build=$(jq -r --arg dev "$device" --arg ver "$version" '
            .devices[$dev].firmwares[]
            | select(.version == $ver)
            | .buildid // empty
        ' "$DIR/resources/firmwares.json" 2>/dev/null | head -1)
    fi

    if [[ -z "$build" ]]; then
        build="$version" # 最终兜底，防止部分极老固件 API 失效
    fi
    local use_mirror=""
    case "$device" in
        iPod1,1) [[ "$build" == 5* || "$build" == 7* ]] && use_mirror=1 ;;
        iPod2,1) [[ "$build" == 7* ]] && use_mirror=1 ;;
    esac

    if [[ -n "$use_mirror" && -z "$version" ]]; then
        case "$build" in
            5A347)  version="2.0"   ;;
            5B108)  version="2.0.1" ;;
            5F136)  version="2.0.2" ;;
            5G77)   version="2.1"   ;;
            5H11)   version="2.2"   ;;
            5H11a)  version="2.2.1" ;;
            5J11)   version="2.2.1" ;;
            7A341)  version="3.0"   ;;
            7A400)  version="3.0.1" ;;
            7C144)  version="3.1"   ;;
            7C144a) version="3.1"   ;;
            7D11)   version="3.1.2" ;;
            7E18)   version="3.1.3" ;;
        esac
    fi

    local ibss_patch=""
    local kc_patch=""

    if [[ "$device" == "iPod2,1" || "${proc:-}" == "1" ]]; then
        if ibss_patch=$(find_patch "iBSS"); then
            log "Using iBSS patch: $ibss_patch"
        else
            ibss_patch="$PATCH_DIR/iBSS.${model}.RELEASE.patch"
            warn "Bundle patch not found, falling back to $ibss_patch"
        fi

        if kc_patch=$(find_patch "kernelcache"); then
            log "Using kernelcache patch: $kc_patch"
        else
            kc_patch="$PATCH_DIR/kernelcache.release.patch"
            warn "Bundle patch not found, falling back to $kc_patch"
        fi

        [[ -s "$ibss_patch" ]] || error "iBSS patch missing: $ibss_patch"
        [[ -s "$kc_patch" ]] || error "kernelcache patch missing: $kc_patch"
    fi

    log "Getting ipsw download links..."
    local ipsw_url=""

    if [[ -n "$use_mirror" && -n "$version" ]]; then
        ipsw_url="https://invoxiplaygames.uk/ipsw/${device}_${version}_${build}_Restore.ipsw"
        log "Using community mirror: $ipsw_url"
    else
        ipsw_url=$(curl -sL "https://api.ipsw.me/v4/device/$device?type=ipsw" 2>/dev/null \
            | "$BIN/jq" -r ".firmwares[] | select(.buildid == \"$build\" or .version == \"$version\") | .url" 2>/dev/null \
            | head -1)
        [[ "$ipsw_url" == "null" ]] && ipsw_url=""

        if [[ -z "$ipsw_url" ]]; then
            warn "Remote API returned no URL; trying local firmwares.json..."
            ipsw_url=$("$BIN/jq" -r --arg dev "$device" --arg sel "$build" --arg ver "$version" '
                .devices[$dev].firmwares[]
                | select(.buildid == $sel or .version == $ver)
                | .url // empty
            ' "$DIR/resources/firmwares.json" 2>/dev/null | head -1)
        fi
    fi

    if [[ -z "$ipsw_url" || "$ipsw_url" == "null" ]]; then
        error "Cannot get ipsw link for $device $build"
        error "Fix: pass --url <direct-ipsw-link> or add url to resources/firmwares.json"
        exit 1
    fi

    log "IPSW URL: $ipsw_url"

    local fw_json
    fw_json=$(fwkey_get "$device" "$build") || error "Failed to fetch firmware keys"

    log "Getting iBSS/iBEC..."
    "$BIN/pzb" -g "Firmware/dfu/iBSS.$model.RELEASE.dfu" "$ipsw_url"
    "$BIN/pzb" -g "Firmware/dfu/iBEC.$model.RELEASE.dfu" "$ipsw_url"
    # 保留原始 img3 副本作为 template（清理时不会删）
    cp "iBSS.$model.RELEASE.dfu" iBSS.orig
    cp "iBEC.$model.RELEASE.dfu" iBEC.orig
    # ---- S5L8900: 额外提取 WTF 并打 Pwnage 2.0 补丁 ----
    if [[ "${proc:-}" == "1" ]]; then
        log "S5L8900: extracting WTF.s5l8900xall.RELEASE.dfu..."
        "$BIN/pzb" -g "Firmware/dfu/WTF.s5l8900xall.RELEASE.dfu" "$ipsw_url" < /dev/null \
            || error "pzb: WTF extraction failed"
        [[ -s "WTF.s5l8900xall.RELEASE.dfu" ]] || error "WTF not extracted"

        local WTF_PATCH="$DIR/resources/patch_32/WTF.s5l8900xall.RELEASE.patch"
        [[ -s "$WTF_PATCH" ]] || {
            error "WTF patch missing: $WTF_PATCH"
            exit 1
        }

        log "S5L8900: patching WTF (Pwnage 2.0)..."
        "$BSPATCH" "WTF.s5l8900xall.RELEASE.dfu" "WTF.patched" "$WTF_PATCH" \
            || error "bspatch WTF failed"
        [[ -s "WTF.patched" ]] || error "WTF.patched not generated"
        log "WTF.patched OK ($(file_size WTF.patched) bytes)"
    fi
    log "Templates saved: iBSS.orig ($(file_size iBSS.orig) bytes), iBEC.orig ($(file_size iBEC.orig) bytes)"
    
    log "Decrypting iBSS..."
    read -r iv key <<< "$(fwkey_ivkey "$fw_json" "iBSS" "$model")"
    if [[ "$device" == "iPod2,1" || "${proc:-}" == "1" ]]; then
        "$BIN/xpwntool" "iBSS.$model.RELEASE.dfu" iBSS.dec -iv "$iv" -k "$key" < /dev/null
    else
        "$BIN/xpwntool" "iBSS.$model.RELEASE.dfu" iBSS.dec -iv "$iv" -k "$key" -decrypt < /dev/null
    fi
    [[ -s iBSS.dec ]] || error "iBSS.dec failed (iv=$iv key=$key)"

    log "Decrypting iBEC..."
    read -r iv key <<< "$(fwkey_ivkey "$fw_json" "iBEC" "$model")"
    "$BIN/xpwntool" "iBEC.$model.RELEASE.dfu" iBEC.dec -iv "$iv" -k "$key" -decrypt

    # ---- iBSS ----
    if [[ "$device" == "iPod2,1" || "${proc:-}" == "1" ]]; then
        log "Patching iBSS (bspatch: ${device})..."
        "$BSPATCH" iBSS.dec iBSS.patched "$ibss_patch"
        [[ -s iBSS.patched ]] || error "bspatch iBSS failed"
        local expected_sz=$(file_size iBSS.dec)
        [[ "$(file_size iBSS.patched)" == "$expected_sz" ]] || \
            warn "bspatch iBSS size mismatch (expected $expected_sz)"
        "$BIN/xpwntool" iBSS.patched iBSS -t iBSS.orig < /dev/null
        [[ -s iBSS ]] || error "iBSS repack failed"
        log "iBSS repacked OK ($(file_size iBSS) bytes)"
    else
        log "Patching iBSS..."
        "$BIN/xpwntool" iBSS.dec iBSS.raw < /dev/null
        [[ -s iBSS.raw ]] || error "iBSS.raw strip failed"

        set +e
        "$BIN/iBoot32Patcher" iBSS.raw iBSS.patched --rsa --debug < /dev/null
        PATCHER_RC=$?
        set -e
        [[ $PATCHER_RC -ne 0 ]] && warn "iBoot32Patcher(iBSS) rc=$PATCHER_RC"
        [[ -s iBSS.patched ]] || error "iBSS.patched MISSING (rc=$PATCHER_RC)"
        log "iBSS patched OK ($(file_size iBSS.patched) bytes, rc=$PATCHER_RC)"

        "$BIN/xpwntool" iBSS.patched iBSS -t iBSS.dec < /dev/null
        [[ -s iBSS ]] || error "iBSS repack failed"
    fi

    if [[ "$device" == "iPad1,1" && "$build" != 9* ]]; then
        log "iPad1,1 non-iOS-5 (build=$build): Getting pwned iBSS"
        patch_ibss
    fi

    # ---- iBEC ----
    if [[ $build == "7"* || $build == "8"* ]] && [[ $device != "iPad"* ]]; then
        log "Non-iPad idevice on iOS 3/4 detected, skipping iBEC patch..."
        cp iBEC.dec iBEC
    else
        log "Patching iBEC..."
        "$BIN/xpwntool" iBEC.dec iBEC.raw < /dev/null
        [[ -s iBEC.raw ]] || error "iBEC.raw strip failed"

        set +e
        "$BIN/iBoot32Patcher" iBEC.raw iBEC.patched --rsa --ticket --debug -b "rd=md0 -v amfi=0xff cs_enforcement_disable=1 pio-error=0" < /dev/null
        PATCHER_RC=$?
        set -e
        [[ $PATCHER_RC -ne 0 ]] && warn "iBoot32Patcher(iBEC) rc=$PATCHER_RC (signal kill on exit). Verifying file..."
        [[ -s iBEC.patched ]] || error "iBEC.patched MISSING (rc=$PATCHER_RC)"
        [[ "$(file_size iBEC.raw)" == "$(file_size iBEC.patched)" ]] || \
            error "iBEC size mismatch"
        log "iBEC patched OK ($(file_size iBEC.patched) bytes, rc=$PATCHER_RC)"

        "$BIN/xpwntool" iBEC.patched iBEC -t iBEC.dec < /dev/null
        [[ -s iBEC ]] || error "iBEC repack failed"
    fi

    if [[ "$iboot_only" == '0' ]]; then
        log "Resolving firmware components..."
        # ---------- 1. 拿到至少一个可解析的 plist ----------
        have_bm=0; have_rp=0
        if "$BIN/pzb" -g BuildManifest.plist "$ipsw_url" < /dev/null 2>/dev/null \
            && [[ -s BuildManifest.plist ]] \
            && plist_valid BuildManifest.plist 'BuildIdentities.0'; then
            have_bm=1
            log "[ok] BuildManifest.plist ($(file_size BuildManifest.plist) bytes)"
        fi
        if "$BIN/pzb" -g Restore.plist "$ipsw_url" < /dev/null 2>/dev/null \
            && [[ -s Restore.plist ]] \
            && plist_valid Restore.plist; then
            have_rp=1
            log "[ok] Restore.plist ($(file_size Restore.plist) bytes)"
        fi
        [[ $have_bm -eq 0 && $have_rp -eq 0 ]] && \
            fatal "Neither BuildManifest.plist nor Restore.plist could be extracted from IPSW"

        # ---------- 2. 从两个 plist 里抽值，谁有就用谁 ----------
        RD_NAME=""; KC_NAME=""; DT_NAME=""

        if [[ $have_bm -eq 1 ]]; then
            RD_NAME=$(plist_extract BuildManifest.plist 'BuildIdentities.0.Manifest.RestoreRamDisk.Info.Path' || true)
            KC_NAME=$(plist_extract BuildManifest.plist 'BuildIdentities.0.Manifest.RestoreKernelCache.Info.Path' || true)
            [[ -z "$KC_NAME" || "$KC_NAME" == "null" ]] && \
                KC_NAME=$(plist_extract BuildManifest.plist 'BuildIdentities.0.Manifest.KernelCache.Info.Path' || true)
            DT_NAME=$(plist_extract BuildManifest.plist 'BuildIdentities.0.Manifest.DeviceTree.Info.Path' || true)
        fi

        # 任何一项没拿到 → 从 Restore.plist 补
        if [[ -z "$RD_NAME" || "$RD_NAME" == "null" || -z "$KC_NAME" || "$KC_NAME" == "null" || -z "$DT_NAME" || "$DT_NAME" == "null" ]]; then
            if [[ $have_rp -eq 0 ]]; then
                "$BIN/pzb" -g Restore.plist "$ipsw_url" < /dev/null 2>/dev/null && have_rp=1 || true
            fi
            if [[ $have_rp -eq 1 ]]; then
                [[ -z "$RD_NAME" || "$RD_NAME" == "null" ]] && RD_NAME=$(plist_extract Restore.plist 'RestoreRamdisk' || true)
                [[ -z "$KC_NAME" || "$KC_NAME" == "null" ]] && KC_NAME=$(plist_extract Restore.plist 'KernelCache' || true)
                [[ -z "$KC_NAME" || "$KC_NAME" == "null" ]] && KC_NAME=$(plist_extract Restore.plist 'KernelCache.Path' || true)
                [[ -z "$DT_NAME" || "$DT_NAME" == "null" ]] && DT_NAME=$(plist_extract Restore.plist 'DeviceTree' || true)
                [[ -z "$DT_NAME" || "$DT_NAME" == "null" ]] && DT_NAME=$(plist_extract Restore.plist 'DeviceTree.Path' || true)
            fi
        fi

        # ---------- 3. 兜底：已知命名规则硬填 ----------
        [[ -z "$KC_NAME" || "$KC_NAME" == "null" ]] && KC_NAME="kernelcache.release.${model}"
        [[ -z "$DT_NAME" || "$DT_NAME" == "null" ]] && DT_NAME="DeviceTree.${model}.img3"

        # ---------- 4. 剥路径，只留文件名 ----------
        RD_NAME=$(basename "${RD_NAME:-}"); [[ "$RD_NAME" == "null" ]] && RD_NAME=""
        KC_NAME=$(basename "${KC_NAME:-}"); [[ "$KC_NAME" == "null" ]] && KC_NAME=""
        DT_NAME=$(basename "${DT_NAME:-}"); [[ "$DT_NAME" == "null" ]] && DT_NAME=""

        [[ -z "$RD_NAME" ]] && fatal "Cannot resolve RestoreRamdisk (both plists failed)"
        [[ -z "$KC_NAME" ]] && fatal "Cannot resolve Kernelcache (both plists failed)"
        [[ -z "$DT_NAME" ]] && fatal "Cannot resolve DeviceTree  (both plists failed)"

        log "RestoreRamdisk: $RD_NAME"
        log "Kernelcache:    $KC_NAME"
        log "DeviceTree:     $DT_NAME"

        # ---------- 5. 真正提取三个文件 ----------
        log "Extracting RestoreRamdisk / Kernelcache / DeviceTree..."
        "$BIN/pzb" -g "$RD_NAME" "$ipsw_url" < /dev/null || fatal "pzb: $RD_NAME failed"
        [[ -s "$RD_NAME" ]] || fatal "$RD_NAME not extracted"

        "$BIN/pzb" -g "$KC_NAME" "$ipsw_url" < /dev/null || fatal "pzb: $KC_NAME failed"
        [[ -s "$KC_NAME" ]] || fatal "$KC_NAME not extracted"

        "$BIN/pzb" -g "Firmware/all_flash/all_flash.${model}.production/$DT_NAME" "$ipsw_url" < /dev/null \
            || fatal "pzb: $DT_NAME failed"
        [[ -s "$DT_NAME" ]] || fatal "$DT_NAME not extracted"
        # 保留原始 kernelcache img3 副本作为 template
        cp "$KC_NAME" Kernelcache.orig
        log "Kernelcache.orig: $(file_size Kernelcache.orig) bytes"

        log "all three extracted OK"

        log "Decrypting RestoreRamdisk..."
        read -r iv key <<< "$(fwkey_ivkey "$fw_json" "RestoreRamdisk" "$model")"
        "$BIN/xpwntool" "$RD_NAME" RestoreRamdisk.dec -iv "$iv" -k "$key" -decrypt

        log "Decrypting Kernelcache..."
        read -r iv key <<< "$(fwkey_ivkey "$fw_json" "Kernelcache" "$model")"
        if [[ "$device" == "iPod2,1" || "${proc:-}" == "1" ]]; then
            "$BIN/xpwntool" "$KC_NAME" kernelcache.dec -iv "$iv" -k "$key" < /dev/null
        else
            "$BIN/xpwntool" "$KC_NAME" kernelcache.dec -iv "$iv" -k "$key" -decrypt < /dev/null
        fi
        [[ -s kernelcache.dec ]] || error "kernelcache.dec failed (src=$KC_NAME)"
        log "kernelcache.dec OK ($(file_size kernelcache.dec) bytes)"

        if [[ "$device" == "iPod2,1" || "${proc:-}" == "1" ]]; then
            log "Patching Kernelcache (bspatch: ${device})..."
            mv kernelcache.dec Kernelcache0.dec
            "$BSPATCH" Kernelcache0.dec Kernelcache.patched "$kc_patch"
            [[ -s Kernelcache.patched ]] || error "bspatch kernelcache failed"
            local patched_sz=$(file_size Kernelcache.patched)
            log "Kernelcache.patched: $patched_sz bytes"
            [[ "$patched_sz" == "$(file_size Kernelcache0.dec)" ]] || \
                warn "WARN: patched size != input size (bspatch may have truncated)"

            # 用 Kernelcache.orig 作为 template（LIK 同款做法）
            [[ -s Kernelcache.orig ]] || error "Kernelcache.orig missing (template)"
            "$BIN/xpwntool" Kernelcache.patched kernelcache.dec -t Kernelcache.orig -iv "$iv" -k "$key" < /dev/null
            [[ -s kernelcache.dec ]] || error "kernelcache.dec repack failed"
            local repacked_sz=$(file_size kernelcache.dec)
            log "kernelcache patched+repacked OK ($repacked_sz bytes)"
            log "Expected size: ~$(file_size Kernelcache.orig) bytes (img3 template size)"
        fi

        if [[ "$device" == "iPod2,1" || "${proc:-}" == "1" ]]; then
            log "iPod2,1: DeviceTree uses original img3 (skip decryption)"
            cp "$DT_NAME" DeviceTree.dec
            [[ -s DeviceTree.dec ]] || error "DeviceTree copy failed"
            log "DeviceTree.dec OK ($(file_size DeviceTree.dec) bytes, un-decrypted img3)"
        else
            log "Decrypting DeviceTree..."
            read -r iv key <<< "$(fwkey_ivkey "$fw_json" "DeviceTree" "$model")"
            "$BIN/xpwntool" "$DT_NAME" DeviceTree.dec -iv "$iv" -k "$key" -decrypt < /dev/null
            [[ -s DeviceTree.dec ]] || error "DeviceTree.dec empty (src=$DT_NAME)"
            log "DeviceTree.dec OK ($(file_size DeviceTree.dec) bytes)"
        fi

        log "Packaging Ramdisk..."
        "$BIN/xpwntool" RestoreRamdisk.dec Ramdisk.raw < /dev/null
        "$BIN/hfsplus" Ramdisk.raw grow 32000000 < /dev/null || error "hfsplus grow failed"

        # ==================== 写入 sbplist（所有 32 位 ramdisk）====================
        [[ -s "$TAR/sbplist_old.tar" ]] || error "sbplist_old.tar missing: $TAR/sbplist_old.tar"
        log "Adding sbplist_old.tar (springboard bypass)..."
        "$BIN/hfsplus" Ramdisk.raw untar "$TAR/sbplist_old.tar" < /dev/null \
            || error "hfsplus untar (sbplist_old.tar) failed"
        log "sbplist_old.tar added OK"

        # ==================== 写入 ssh（按架构分流）====================
        if [[ "$device" == "iPod2,1" || "${proc:-}" == "1" ]]; then
            SSH_TAR_GZ="$TAR/ssh_old.tar.gz"
            SSH_TAR="$TAR/ssh_old.tar"
            SSH_LABEL="ssh_old (ARMv6 legacy tools)"
        else
            SSH_TAR_GZ="$TAR/ssh32.tar.gz"
            SSH_TAR="$TAR/ssh32.tar"
            SSH_LABEL="ssh32 (generic 32-bit ARMv7 tools)"
        fi

        [[ -s "$SSH_TAR_GZ" ]] || error "$(basename "$SSH_TAR_GZ") missing: $SSH_TAR_GZ"

        # 解压 .tar.gz → .tar（.tar 已存在则跳过，避免重复解压）
        if [[ ! -s "$SSH_TAR" ]]; then
            log "Unpacking $(basename "$SSH_TAR_GZ")..."
            gzip -d -k "$SSH_TAR_GZ" || error "gzip failed: $SSH_TAR_GZ"
        fi
        [[ -s "$SSH_TAR" ]] || error "Unpack failed, no $(basename "$SSH_TAR")"

        log "Adding $SSH_LABEL..."
        "$BIN/hfsplus" Ramdisk.raw untar "$SSH_TAR" < /dev/null \
            || error "hfsplus untar ($(basename "$SSH_TAR")) failed, ramdisk will NOT boot properly"
        log "ssh added OK"

        log "Adding platform description..."
        echo "placeholder" > "$device"
        "$BIN/hfsplus" Ramdisk.raw add "$device" "/$device" < /dev/null \
            || { warn "Platform description adding failed..."; warn "You cannot use the [Install Jailbreak (32bit)] option on the Utilities Panel"; sleep 2; }
        rm -f "$device"
        log "added platform description"

        # ==================== 重新封装 ====================
        "$BIN/xpwntool" Ramdisk.raw ramdisk.dmg -t RestoreRamdisk.dec < /dev/null
        [[ -s ramdisk.dmg ]] || error "ramdisk.dmg not generated"
        log "ramdisk.dmg OK ($(file_size ramdisk.dmg))"

        log "Cleaning cached files..."
        rm -f *.raw *.patched *.dfu "$KC_NAME" RestoreRamdisk.dec "$RD_NAME" "$DT_NAME"
        # 保留: iBSS.orig iBEC.orig Kernelcache.orig 作为 template
        # 保留: $TAR/*.tar（解压后的，下次复用免重复解压）
        log "Build Completed!"
    else
        log "Successfully downloaded & patched iBoot components"
    fi
}

# ==================== 引导阶段 ====================
load_ramdisk() {
    cd "$WORK" || error "Cannot enter $WORK"
    if [[ "$iboot_only" == '1' ]]; then
        for f in iBoot.patched.bin; do
            [[ ! -s "$f" ]] && error "$f not found in $WORK. Please rebuild."
        done
    else
        for f in ramdisk.dmg iBSS iBEC DeviceTree.dec kernelcache.dec; do
            [[ ! -s "$f" ]] && error "$f not found in $WORK. Please rebuild."
        done
    fi
    if [[ "$device" == "iPad1,1" && "$build" != 9* ]]; then
        [[ -s pwnediBSS.dfu ]] || error "pwnediBSS.dfu missing for iPad1,1 non-iOS-5, rebuild"
    fi
    if [[ "${proc:-}" == "1" ]]; then
        [[ -s "WTF.s5l8900xall.RELEASE.patch" ]] || error "WTF.s5l8900xall.RELEASE.patch missing for S5L8900, rebuild" && exit
    fi
    # ==================== pwn + 发送 iBSS/iBEC + 等待 Recovery ====================
    if [[ "$is_kdfu" == "1" && "$checkm8_a5" == "0" ]]; then
        # ---------- kDFU：已 pwn，跳过 DFU 等待和 pwn，直接发 iBEC ----------
        checkkdfu
        log "Continue to boot (kDFU)..."
    else
        if "$BIN/irecovery" -q 2>/dev/null | grep -qi "PWND"; then
            log "Device already pwned, skipping pwn tool."
        else
            # ---------- 等 DFU ----------
            log "Waiting for DFU mode device 120s timeout, Ctrl+C to abort)..."
            n=120
            until "$BIN/irecovery" -q 2>/dev/null | grep -q "MODE: DFU"; do
                sleep 1
                [[ $((--n)) -le 0 ]] && error "Timeout waiting for DFU. Put device into DFU mode."
            done
            # pwn stage, only handles device pwning/checking
            if [[ $proc == 5 ]]; then
                if [[ "$checkm8_a5" == "1" || "$is_kdfu" == "1" ]]; then
                    error "A5(X) device is NOT in pwnDFU/kDFU mode."
                    error "Put the device in PWNED DFU via checkm8-a5 (Arduino + USB Host Shield) first,"
                    error "then re-run this script. Or use kDFU mode instead."
                    exit 1
                else
                    error "A5(X) devices must use either kDFU or checkm8_a5 via Arduino"
                    error "Please click [how to use this thing] and read question 0 in the troubleshooting section"
                    error "Or enter pwnDFU mode via checkm8_a5."
                    exit 1
                fi
            elif [[ $proc == 1 ]]; then
                log "S5L8900: sending patched WTF (Pwnage 2.0)..."
                [[ -s "WTF.s5l8900xall.RELEASE.patch" ]] || error "WTF.patched missing, rebuild"
                "$BIN/irecovery" -f "WTF.s5l8900xall.RELEASE.patch" || error "irecovery -f WTF.patched failed"

                log "Waiting for pwned WTF (SRTG, up to 30s)..."
                local srtg="" n_wtf=30
                while (( n_wtf > 0 )); do
                    srtg=$("$BIN/irecovery" -q 2>/dev/null | awk -F': ' '/^SRTG/ {print $2; exit}')
                    if [[ -n "$srtg" && "$srtg" == "iBoot-636.66.3x" ]]; then
                        break
                    fi
                    sleep 1
                    n_wtf=$((n_wtf - 1))
                done

                if [[ -z "$srtg" || "$srtg" != iBoot-* ]]; then
                    error "S5L8900 not pwned (SRTG=${srtg:-<none>})"
                    error "Try a USB-A port or USB-C to USB-A dongle; S5L8900 is picky about USB controllers"
                    exit 1
                fi
                log "S5L8900 pwned (SRTG=$srtg)"
            elif [[ $proc == 4 ]]; then
                tool="primepwn"
                if [[ "$(uname -s)" == "Darwin" && $device_type != "iPod2,1" ]]; then
                    tool="ipwnder_lite"
                fi
                log "Placing device to pwnDFU mode using $tool"
                print "* If pwning fails and gets stuck, you can press Ctrl+C to cancel, then re-enter DFU and retry."
                if [[ $tool == "ipwnder_lite" ]]; then
                    mkdir -p image3 "$DIR/resources/image3"
                    cp "$DIR/resources/image3"/* image3/ 2>/dev/null
                    "$BIN/ipwnder" -pv
                    cp image3/* "$DIR/resources/image3/" 2>/dev/null
                    log "gaster reset"
                    "$BIN"/gaster reset
                elif [[ $tool == "primepwn" ]]; then
                    "$BIN"/primepwn
                fi
                checkpwn
            elif [[ $proc == 6 ]]; then
                tool="litera1n"
                if [[ "$(uname -s)" == "Darwin" ]]; then
                    tool="ipwnder32"
                    if [[ $platform_arch == "arm64" ]]; then
                        tool="ipwnder_lite"
                    fi
                elif [[ $device_type == "iPhone5,"* ]]; then
                    tool="a6meowing"
                fi
                log "Placing device to pwnDFU mode using $tool"
                print "* If pwning fails and gets stuck, you can press Ctrl+C to cancel, then re-enter DFU and retry."
                if [[ $tool == "ipwnder_lite" ]]; then
                    mkdir -p image3 "$DIR/resources/image3"
                    cp "$DIR/resources/image3"/* image3/ 2>/dev/null
                    "$BIN/ipwnder" -pv
                    cp image3/* "$DIR/resources/image3/" 2>/dev/null
                    log "gaster reset"
                    "$BIN"/gaster reset
                elif [[ $tool == "a6meowing" ]]; then
                    "$BIN"/a6meowing
                elif [[ $tool == "litera1n" ]]; then
                    "$BIN"/litera1n -p
                elif [[ $tool == "ipwnder32" ]]; then
                    "$BIN/ipwnder32" -p --noibss
                fi
                checkpwn
            fi
        fi
    fi
    
    # pwned recovery - iboot branch, only handles ibss/ibec
    if [[ $is_kdfu == 1 ]]; then
        log "kDFU = pwned iBSS, skipped iBSS"
        sleep 0.3
        log "Sending iBEC..."
        "$BIN"/irecovery -f iBEC
        "$BIN"/irecovery -c go
        checkrec
    elif [[ $proc == 5 ]]; then
        log "A5: sending unpacked iBSS..."
        device_send_unpacked_ibss
        sleep 2
        log "Sending iBEC..."
        "$BIN"/irecovery -f iBEC
        sleep 1
        "$BIN"/irecovery -c go
        checkrec
    elif [[ "$build" == 7* || "$build" == 8* ]] && [[ "$device" != iPad* ]]; then
        log "Sending iBSS..."
        "$BIN/irecovery" -f iBSS
        sleep 2
        log "Non-iPad iOS 3/4: skipping iBEC, waiting for Recovery..."
        checkrec
    elif [[ "$device" == "iPad1,1" && "$build" != 9* ]]; then
        log "iPad1,1 non-iOS-5 (build=$build): sending pwnediBSS.dfu + iBEC"
        [[ -s pwnediBSS.dfu ]] || error "pwnediBSS.dfu missing, rebuild with patch_ibss"
        "$BIN/irecovery" -f pwnediBSS.dfu
        sleep 2
        log "Sending iBEC..."
        "$BIN/irecovery" -f iBEC
        sleep 1
        "$BIN"/irecovery -c go
        checkrec
    elif [[ $proc = 6 ]]; then
        device_send_unpacked_ibss
        device_srtg="$(echo "$idi_output" | awk '/^SRTG/ {print $2}')"
        if [[ $device_srtg != "iBoot"* ]]; then
            log "Found device in pwned iBSS mode."
        else
            device_pwnerror
        fi
    else
        log "Sending iBSS..."
        "$BIN"/irecovery -f iBSS
        sleep 3
        log "Sending iBEC..."
        "$BIN"/irecovery -f iBEC
        sleep 2
        checkrec
    fi

    if [[ "$iboot_only" = '0' ]]; then
        log "Sending Ramdisk..."
        "$BIN/irecovery" -f ramdisk.dmg
        log "Running ramdisk (with ramdisk-delay sync)"
        "$BIN/irecovery" -c "getenv ramdisk-delay" || warn "getenv ramdisk-delay failed (continuing)"
        sleep 1
        "$BIN/irecovery" -c "ramdisk"
        sleep 1

        log "Sending DeviceTree..."
        "$BIN/irecovery" -f DeviceTree.dec
        log "Running devicetree"
        "$BIN/irecovery" -c "devicetree"
        sleep 1

        log "Sending KernelCache..."
        "$BIN/irecovery" -f kernelcache.dec
        sleep 1

        log "Executing bootx..."
        if ! "$BIN/irecovery" -c "bootx"; then
            error "bootx command failed at irecovery level"
        fi
        log "bootx sent. Waiting 5s for kernel handoff..."
        sleep 5
        log "bootx complete. Check device screen."
        log "- If black screen with verbose text/apple logo+empty bar → kernel is running"
        log "- If white screen → kernel stuck before verbose init"
        log "- If nothing changes → try 'nc -zv 192.168.0.1 22' after 30s"
    else
        log "Successfully loaded iBoot components."
    fi
}
# ==================== 主逻辑控制 ====================

if [[ "$action" == "boot" ]]; then
    cd "$WORK" || error "Cannot enter $WORK directory. Please build first!"
    load_ramdisk
else
    # 制作模式
    if [[ -s "$WORK/ramdisk.dmg" && "$force_build" != "1" ]]; then
        log "Found cached ramdisk: $WORK"
        log "Skipping ramdisk creation"
    else
        build_ramdisk
    fi

    if [[ "$build_only" == "1" ]]; then
        exit 0
    fi

    log "Proceeding to load ramdisk..."
    cd "$WORK"
    load_ramdisk
fi