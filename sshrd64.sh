#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR" || exit 1

force_build=0
iboot_only=0
use_proxy=0
build_only=0
_remaining=()
for _arg in "$@"; do
    case "$_arg" in
        --force) force_build=1 ;;
        --iboot) iboot_only=1 ;;
        --proxy) use_proxy=1 ;;
        --boot) build_only=0 ;;
        *) _remaining+=("$_arg") ;;
    esac
done
set -- "${_remaining[@]}"
if [[ "$iboot_only" == '1' ]]; then
    force_build=0
fi
if [[ "$use_proxy" == '1' ]]; then
    proxy="https://gh-proxy.org/raw.githubusercontent.com"
else
    proxy="https://raw.githubusercontent.com"
fi

version="$1"
trollstore_app="${2:-Tips}"
trollstore_app="${trollstore_app%.app}"
bindir="$DIR/bin"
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


color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

echo_code() { echo "${color_B}    ${1}${color_N}"; }
echo_text() { echo "${color_G}[*] ${1}${color_N}"; }
echo_warn() { echo "${color_Y}[WARNING] ${1}${color_N}"; }
echo_input() { echo "${color_Y}[Input] ${1}${color_N}"; }
echo_error() { echo "${color_R}[ERROR] ${1}${color_N}"; }
print() { echo "${color_B}${1}${color_N}"; }

if [[ "$(uname -s)" == "Darwin" ]]; then
    bin="$bindir/Darwin"
elif [[ "$(uname -s)" == "Linux" ]]; then
    if [[ "$(uname -m)" == "x86_64" ]]; then
        bin="$bindir/Linux/x86_64"
    elif [[ "$(uname -m)" == "arm64" ]]; then
        bin="$bindir/Linux/arm64"
    else
        echo_error "Unsupported CPU architecture! Please use a x86_64 or arm64 CPU to run it."
        exit
    fi
else
    echo_error "Unsupported OS!"
    exit
fi

if [ "$(uname -s)" == "Linux" ]; then
    for _libdir in \
        "$bin/Linux/x86_64/lib" \
        "$bin/Linux/arm64/lib"; do
        if [ -d "$_libdir" ]; then
            export LD_LIBRARY_PATH="$_libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
            echo "$_libdir"
            echo "$LD_LIBRARY_PATH"
            break
        fi
    done
    unset _libdir
fi

# move /usr/bin/tar to root-dir/bin/Linux/$(uname -m)/gtar

if [[ "$(uname -s)" == "Linux" && -z "$bin/gtar" ]]; then
    if [[ -z "$(which tar)" ]]; then
        echo_error "Cannot find /usr/bin/tar, Please obtain the source code of *** GNU Tar *** (not bsdtar or any other tars),"
        echo_error "compile the binary, rename it to 'gtar', and place it under bin/Linux/your_arch/gtar."
        exit
    else
        echo "$linuxPassword" | sudo -S cp "$(which tar)" "$bin/gtar"
    fi
fi

# start usbmuxd

if [ "$(uname)" = 'Linux' ]; then
    echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    sleep .1
    echo "$linuxPassword" | sudo -S "$bin/usbmuxd" -pf > /dev/null 2>&1 &
    sleep .1
fi

ERR_HANDLER () {
    [ $? -eq 0 ] && exit
    echo_error "An error occurred"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
}

fwkey_get() {
    local device="$1"
    local build="$2"
    local cache_dir="resources/fwkey"
    local cache_file="$cache_dir/${device}_${build}.json"
    local base_url="$proxy/LukeZGD/Legacy-iOS-Kit-Keys/033cbc09511de587e1ea4255e26662be543cbb51"
    local url="${base_url}/${device}/${build}/index.html"

    mkdir -p "$cache_dir"

    if [ -s "$cache_file" ] && "$bin"/jq -e '.keys' "$cache_file" > /dev/null 2>&1; then
        cat "$cache_file"
        return 0
    fi

    echo_text "Fetching firmware keys: ${device} ${build}" >&2
    if ! curl -sL "$url" -o "$cache_file"; then
        rm -f "$cache_file"
        return 1
    fi

    if ! "$bin"/jq -e '.keys' "$cache_file" > /dev/null 2>&1; then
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
        iv=$(printf '%s' "$json" | "$bin"/jq -r --arg img "$image" --arg bp "$board_prefix" \
            '.keys[] | select(.image | startswith($img)) | select(.filename | contains($bp)) | .iv' 2>/dev/null | head -1)
        key=$(printf '%s' "$json" | "$bin"/jq -r --arg img "$image" --arg bp "$board_prefix" \
            '.keys[] | select(.image | startswith($img)) | select(.filename | contains($bp)) | .key' 2>/dev/null | head -1)
    fi
    if [ -z "$iv" ] || [ -z "$key" ] || [ "$iv" = "null" ] || [ "$key" = "null" ]; then
        iv=$(printf '%s' "$json" | "$bin"/jq -r --arg img "$image" '.keys[] | select(.image == $img) | .iv' 2>/dev/null | head -1)
        key=$(printf '%s' "$json" | "$bin"/jq -r --arg img "$image" '.keys[] | select(.image == $img) | .key' 2>/dev/null | head -1)
    fi
    if [ -n "$iv" ] && [ -n "$key" ] && [ "$iv" != "null" ] && [ "$key" != "null" ]; then
        printf '%s%s' "$iv" "$key"
    fi
}

trap ERR_HANDLER EXIT

get_info_from_normal() {
    if "$bin"/ideviceinfo -s > /dev/null 2>&1; then
        deviceid=$("$bin"/ideviceinfo -s -k ProductType) || return 1
        ecid=$("$bin"/ideviceinfo -s -k UniqueChipID) || return 1
        check=""
        replace=""
        case $deviceid in
            # A7
            iPhone6,1) check="0x8960"; replace="n51ap";;
            iPhone6,2) check="0x8960"; replace="n53ap";;
            iPad4,1)  check="0x8960"; replace="j71ap";;
            iPad4,2)  check="0x8960"; replace="j72ap";;
            iPad4,3)  check="0x8960"; replace="j73ap";;
            iPad4,4)  check="0x8960"; replace="j85ap";;
            iPad4,5)  check="0x8960"; replace="j86ap";;
            iPad4,6)  check="0x8960"; replace="j87ap";;
            iPad4,7)  check="0x8960"; replace="j85map";;
            iPad4,8)  check="0x8960"; replace="j86map";;
            iPad4,9)  check="0x8960"; replace="j87map";;
            # A8 / A8X
            iPhone7,1) check="0x7000"; replace="n56ap";;
            iPhone7,2) check="0x7000"; replace="n61ap";;
            iPad5,1)   check="0x7000"; replace="j96ap";;
            iPad5,2)   check="0x7000"; replace="j97ap";;
            iPad5,3)   check="0x7001"; replace="j81ap";;
            iPad5,4)   check="0x7001"; replace="j82ap";;
            # A9（Samsung 0x8000 / TSMC 0x8003，normal 模式按 ProductType 只能猜默认值）
            iPhone8,1) check="0x8000"; replace="n71ap";;
            iPhone8,2) check="0x8000"; replace="n66ap";;
            iPhone8,4) check="0x8003"; replace="n69ap";;
            # A9X
            iPad6,3) check="0x8001"; replace="j127ap";;
            iPad6,4) check="0x8001"; replace="j128ap";;
            iPad6,7) check="0x8001"; replace="j98aap";;
            iPad6,8) check="0x8001"; replace="j99aap";;
            # A9 (iPad 5) — TSMC，修正原 j71sap/0x8000 错误
            iPad6,11) check="0x8003"; replace="j71tap";;
            iPad6,12) check="0x8003"; replace="j72tap";;
            # A10
            iPhone9,1) check="0x8010"; replace="d10ap";;
            iPhone9,3) check="0x8010"; replace="d101ap";;
            iPhone9,2) check="0x8010"; replace="d11ap";;
            iPhone9,4) check="0x8010"; replace="d111ap";;
            iPod9,1)   check="0x8010"; replace="n112ap";;
            # A10X
            iPad7,1) check="0x8011"; replace="j71sap";;
            iPad7,2) check="0x8011"; replace="j72sap";;
            iPad7,3) check="0x8011"; replace="j207ap";;
            iPad7,4) check="0x8011"; replace="j208ap";;
            iPad7,5) check="0x8010"; replace="j171ap";;
            iPad7,6) check="0x8010"; replace="j172ap";;
            # A11 — 修正原 0x8011 / d22ap 错误
            iPhone10,1) check="0x8015"; replace="d20ap";;
            iPhone10,4) check="0x8015"; replace="d201ap";;
            iPhone10,2) check="0x8015"; replace="d21ap";;
            iPhone10,5) check="0x8015"; replace="d211ap";;
            iPhone10,3) check="0x8015"; replace="d22ap";;
            iPhone10,6) check="0x8015"; replace="d221ap";;
            *) check=""; replace="";;
        esac
        return 0
    fi
    return 1
}

get_info_from_irecovery() {
    local out
    out=$("$bin"/irecovery -q 2>/dev/null) || return 1
    [ -z "$out" ] && return 1

    deviceid=$(printf '%s\n' "$out" | awk -F': ' '/^PRODUCT:/ {print $2; exit}')
    check=$(printf '%s\n' "$out"    | awk -F': ' '/^CPID:/    {print $2; exit}')
    replace=$(printf '%s\n' "$out"  | awk -F': ' '/^MODEL:/   {print $2; exit}')

    # ECID：优先括号内十进制，其次 0x，再次裸十六进制
    ecid=$(printf '%s\n' "$out" | grep -oE 'ECID:[^(]*\([0-9]+\)' | grep -oE '\([0-9]+\)' | head -1 | tr -d '()')
    if [ -z "$ecid" ]; then
        local raw
        raw=$(printf '%s\n' "$out" | tr -d ' ' | grep -oE 'ECID:0[xX][0-9a-fA-F]+' | sed 's/^ECID://' | head -1)
        if [ -n "$raw" ]; then
            ecid=$(printf '%d' "$raw" 2>/dev/null)
        else
            raw=$(printf '%s\n' "$out" | tr -d ' ' | grep -oE 'ECID:[0-9a-fA-F]+' | sed 's/^ECID://' | head -1)
            [ -n "$raw" ] && ecid=$(printf '%d' "0x$raw" 2>/dev/null)
        fi
    fi

    [ -n "$deviceid" ] && [ -n "$check" ] && [ -n "$replace" ]
}

get_cpid_model_from_irecovery() {
    local out c m
    out=$("$bin"/irecovery -q 2>/dev/null) || return 1
    [ -z "$out" ] && return 1
    c=$(printf '%s\n' "$out" | awk -F': ' '/^CPID:/ {print $2; exit}')
    m=$(printf '%s\n' "$out" | awk -F': ' '/^MODEL:/ {print $2; exit}')
    [ -n "$c" ] && [ -n "$m" ] || return 1
    check="$c"
    replace="$m"
    return 0
}

ver_ge() {
    local IFS=.
    local i
    local -a v1=($1) v2=($2)
    for ((i=${#v1[@]}; i<${#v2[@]}; i++)); do v1[i]=0; done
    for ((i=0; i<${#v1[@]}; i++)); do
        [[ -z "${v2[i]}" ]] && v2[i]=0
        if ((10#${v1[i]} > 10#${v2[i]})); then return 0; fi
        if ((10#${v1[i]} < 10#${v2[i]})); then return 1; fi
    done
    return 0
}

# ===== help =====
if [ "$version" = "-h" ] || [ "$version" = "--help" ] || [ "$version" = "help" ]; then
    echo_text "Basic usage:"
    echo_code "./sshrd64.sh <version>        # build ramdisk (skip if already exists)"
    echo_code "./sshrd64.sh <version> --force-build   # force rebuild"
    echo_code "./sshrd64.sh                  # auto-detect device AND version (normal mode only)"
    echo_code "./sshrd64.sh boot <folder>    # boot a saved ramdisk"
    echo_code "./sshrd64.sh ssh              # ssh into booted ramdisk"
    echo_code "./sshrd64.sh clean [folder|all]"
    exit 0
fi

if [ ! -e resources/sshtars/ssh64.tar ] && [ "$(uname)" = 'Linux' ]; then
    gzip -d -k resources/sshtars/ssh64.tar.gz
    gzip -d -k resources/sshtars/iram.tar.gz
fi

if [ "$(uname)" = 'Darwin' ]; then
    /usr/bin/xattr -cr "$bin"
fi

chmod -R 777 "$(uname)" userdata > /dev/null 2>&1 || true

# ===== clean =====
if [ "$1" = 'clean' ]; then
    if [ -z "$2" ]; then
        echo_text "Available Ramdisks:"
        find sshramdisk -maxdepth 1 -mindepth 1 -type d -exec basename {} \; 2>/dev/null || echo "  (None)"
        echo_text "Usage: ./sshrd.sh clean <folder_name|all>"
        exit 1
    fi
    if [ "$2" = "all" ]; then
        rm -rf sshramdisk work 12rd resources/sshtars/*.tar .DS_Store */.DS_Store */*/.DS_Store
        echo_text "Removed all Ramdisks and temporary files."
    else
        if [ -d "sshramdisk/$2" ]; then
            rm -rf "sshramdisk/$2"
            echo_text "Removed Ramdisk: $2"
        else
            echo_error "Folder '$2' does not exist."
        fi
    fi
    exit
elif [ "$1" = 'boot' ]; then
    if [ ! -d sshramdisk ] || [ -z "$(find sshramdisk -maxdepth 1 -mindepth 1 -type d 2>/dev/null)" ]; then
        echo_error "Please create an SSH ramdisk first!"
        exit
    fi

    # 等待 DFU
    if [ "$(uname)" = 'Darwin' ]; then
        while ! ("$bin"/irecovery -q 2>/dev/null | grep 'MODE: DFU' > /dev/null 2>&1); do
            echo_text "Waiting for device in DFU mode"
            sleep 1
        done
    else
        while ! (lsusb 2> /dev/null | grep ' Apple, Inc. Mobile Device (DFU Mode)' >> /dev/null); do
            echo_text "Waiting for device in DFU mode"
            sleep 1
        done
    fi

    # 读取设备信息
    check=$("$bin"/irecovery -q | grep CPID | sed 's/CPID: //')
    replace=$("$bin"/irecovery -q | grep MODEL | sed 's/MODEL: //')
    deviceid=$("$bin"/irecovery -q | grep PRODUCT | sed 's/PRODUCT: //')
    ecid=$(printf "%d" "$("$bin"/irecovery -q | grep ECID | sed 's/ECID: //' | awk '{print $NF}' | tr -d '()')")
    echo_text "CPID: "$check"   MODEL: "$replace"   PRODUCT: "$deviceid"   ECID: "$ecid""

    # 选择 ramdisk 目录
    if [[ "$iboot_only" == '0' ]]; then
        if [ -n "$2" ]; then
            # $2 可能是：版本号（14.4）、完整目录名（<ecid>-<device>-<ver>）、或路径
            if [ -d "$2" ]; then
                BOOT_DIR="$2"
            elif [ -d "sshramdisk/$2" ]; then
                BOOT_DIR="sshramdisk/$2"
            elif [ -d "sshramdisk/${ecid}-${deviceid}-${2}" ]; then
                BOOT_DIR="sshramdisk/${ecid}-${deviceid}-${2}"
            else
                echo_error "No Ramdisk found for '$2'"
                echo_error "  tried: $2"
                echo_error "  tried: sshramdisk/$2"
                echo_error "  tried: sshramdisk/${ecid}-${deviceid}-${2}"
                echo_text "Available ramdisks:"
                find sshramdisk -maxdepth 1 -mindepth 1 -type d -exec basename {} \; 2>/dev/null | sed 's/^/    /'
                exit 1
            fi
            echo_text "Selected: $(basename "$BOOT_DIR")"
        else
            BOOT_DIR=$(find sshramdisk -maxdepth 1 -type d -name "${ecid}-${deviceid}-*" 2>/dev/null | sort | tail -n 1)
            if [ -z "$BOOT_DIR" ]; then
                BOOT_DIR=$(find sshramdisk -maxdepth 1 -type d -name "*-${deviceid}-*" 2>/dev/null | sort | tail -n 1)
            fi
            if [ -z "$BOOT_DIR" ]; then
                echo_error "No Ramdisk found for $deviceid ($ecid)."
                echo_text "Available:"
                find sshramdisk -maxdepth 1 -mindepth 1 -type d -exec basename {} \; 2>/dev/null
                exit
            fi
            echo_text "Auto-selected: $(basename "$BOOT_DIR")"
        fi
    

        # 检查完整性
        if [ ! -d "$BOOT_DIR" ] || [ ! -e "$BOOT_DIR/iBSS.img4" ] || [ ! -e "$BOOT_DIR/iBEC.img4" ] || [ ! -e "$BOOT_DIR/kernelcache.img4" ] || [ ! -e "$BOOT_DIR/devicetree.img4" ] || [ ! -e "$BOOT_DIR/ramdisk.img4" ] || [ ! -e "$BOOT_DIR/version.txt" ]; then
            echo_error "Ramdisk incomplete in $BOOT_DIR!"
            exit
        fi
        if [ ! -e "$BOOT_DIR/$replace" ]; then
            echo_error "Ramdisk model does not match device model, please re-create ramdisk!"
            echo_error "device MODEL (irecovery): $replace"
            echo_error "markers in $(basename "$BOOT_DIR"): $(find "$BOOT_DIR" -maxdepth 1 -name '*ap' -exec basename {} \; 2>/dev/null | tr '\n' ' ')"
            exit 1
        fi
    

        major=$(cat "$BOOT_DIR/version.txt" | awk -F. '{print $1}')
        minor=$(cat "$BOOT_DIR/version.txt" | awk -F. '{print $2}')
        major=${major:-0}
        minor=${minor:-0}
        echo_text "Ramdisk Version: "$(cat "$BOOT_DIR/version.txt")""
    fi
    if [[ "$iboot_only" == '1' ]]; then
        BOOT_DIR="$DIR/sshramdisk"
    fi
    if [ "$check" = '0x8960' ] && [ "$(uname)" = 'Linux' ]; then
        device_pwnd="$("$bin"/irecovery -q | grep "PWND" | cut -c 7-)"
        if [ -z "$device_pwnd" ]; then
            echo_warn "Linux and A7 device detected, please use ipwnder_lite to enter pwnDFU mode first, you may continue booting, but pwnDFU process will likely fail"
            echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
            sleep 10
            echo_text "gaster pwn"
            "$bin"/gaster pwn
        else
            echo_text "Pwned: "$device_pwnd""
        fi
    else
        echo_text "gaster pwn"
        "$bin"/gaster pwn
    fi
    echo "$BOOT_DIR"
    echo_text "gaster reset"
    "$bin"/gaster reset
    echo_text "Sending iBSS..."
    "$bin"/irecovery -f "$BOOT_DIR/iBSS.img4"
    sleep 5
    echo_text "Sending iBEC..."
    "$bin"/irecovery -f "$BOOT_DIR/iBEC.img4"
    sleep 3
    if [ "$check" = '0x8010' ] || [ "$check" = '0x8015' ] || [ "$check" = '0x8011' ] || [ "$check" = '0x8012' ]; then
        "$bin"/irecovery -c go
    fi
    sleep 3
    if ! ("$bin"/irecovery -q | grep 'MODE: Recovery' > /dev/null 2>&1); then
        echo_error "Unable to find device in recovery mode, unplug and replug device now"
    fi
    while ! ("$bin"/irecovery -q | grep 'MODE: Recovery' > /dev/null 2>&1); do
        sleep 1
    done
    if [[ "$iboot_only" == '1' ]]; then
        echo_text "Successfully entered iBSS recovery mode."
        find "$BOOT_DIR" -maxdepth 1 -type f -delete
    else
        echo_text "Sending ramdisk..."
        "$bin"/irecovery -f "$BOOT_DIR/ramdisk.img4"
        "$bin"/irecovery -c ramdisk
        if [ "$major" -ge 16 ]; then
            echo_text "Sending SEP firmware..."
            "$bin"/irecovery -f "$BOOT_DIR/sep-firmware.img4"
            echo_text "Sending Restore SEP..."
            "$bin"/irecovery -c rsepfirmware
        fi
        echo_text "Sending DeviceTree..."
        "$bin"/irecovery -f "$BOOT_DIR/devicetree.img4"
        "$bin"/irecovery -c devicetree
        if [ "$major" -ge 12 ]; then
            echo_text "Sending Trustcache..."
            "$bin"/irecovery -f "$BOOT_DIR/trustcache.img4"
            "$bin"/irecovery -c firmware
        fi
        echo_text "Sending kernelcache..."
        "$bin"/irecovery -f "$BOOT_DIR/kernelcache.img4"
        echo_text "Setting boot-args via setenvnp..."
        "$bin"/irecovery -c "setenvnp boot-args rd=md0 debug=0x2014e -v wdt=-1" \
            || "$bin"/irecovery -c "setenv boot-args rd=md0 debug=0x2014e -v wdt=-1" \
            || echo_warn "setenvnp/setenv failed, kernel may not boot ramdisk"
        echo_text "Booting..."
        "$bin"/irecovery -c bootx

        echo_text "Device should now show code waterfall on screen."
        exit
    fi
fi

# ===== 设备信息获取：正常模式 → DFU/Recovery → 报错 =====
if get_info_from_normal; then
    echo_text "Detected via ideviceinfo: ${deviceid} (CPID: ${check:-?}, BoardID: ${replace:-?})"
    if [ -z "$check" ] || [ -z "$replace" ]; then
        if get_cpid_model_from_irecovery; then
            echo_text "Filled CPID/MODEL via irecovery: ${check} / ${replace}"
        else
            echo_error "Unknown device ${deviceid} (not in case table), and irecovery cannot read CPID/MODEL."
            echo_error "Put device in DFU/recovery mode and retry."
            exit 1
        fi
    fi
elif get_info_from_irecovery; then
    echo_text "Detected via irecovery: ${deviceid} (BoardID: ${replace}, CPID: ${check})"
else
    echo_error "Cannot detect device."
    echo_error "Connect the device in normal mode (trusted) or DFU/Recovery, then retry."
    exit 1
fi

# 如果 version 还没定（正常模式能拿到），从 ideviceinfo 补
if [ -z "$version" ]; then
    version=$("$bin"/ideviceinfo -s -k ProductVersion 2>/dev/null) || {
        echo_error "Cannot detect iOS version. Pass it explicitly: ./sshrd64.sh <version>"
        exit 1
    }
fi

ecid="${ecid:-0}"
echo_text "CPID: ${check}   MODEL: ${replace}   PRODUCT: ${deviceid}   ECID: ${ecid}   iOS: ${version}"

# ===== 计算 major/minor/patch（此时 version 一定非空）=====
major=$(echo "$version" | cut -d. -f1)
minor=$(echo "$version" | cut -d. -f2)
patch=$(echo "$version" | cut -d. -f3)

if ! [[ "$major" =~ ^[0-9]+$ ]]; then
    echo_error "Invalid iOS version: '$version'"
    echo_error "Usage: ./sshrd64 <version>   e.g. ./sshrd64.sh 15.8.8"
    exit 1
fi

# ===== 修改 4：移除制作流程中的 gaster pwn =====
# "$bin"/gaster pwn   <-- 已删除

if ([ "$deviceid" = 'iPad7,11' ] || [ "$deviceid" = 'iPad7,12' ]) && [ "$major" -ge 18 ]; then
    echo_warn "Unable to patch 18.x iBSS and iBEC with current iBoot64Patcher, will create 17.0 ramdisk"
    sleep 2
    echo_warn "Waiting 5s to proceed, Click [Exit Task] to cancel operation if you want to quit"
    sleep 5
    ipswurl=$(curl -sL "https://api.ipsw.me/v4/device/$deviceid?type=ipsw" | "$bin"/jq '.firmwares | .[] | select(.version=="'17.0'")' | "$bin"/jq -s '.[0] | .url' --raw-output)
elif ([ "$deviceid" = 'iPad6,3' ] || [ "$deviceid" = 'iPad6,4' ] || [ "$deviceid" = 'iPad6,7' ] || [ "$deviceid" = 'iPad6,8' ] || [ "$deviceid" = 'iPad6,11' ] || [ "$deviceid" = 'iPad6,12' ]) && [ "$major" -eq 16 ]; then
    echo_warn "Unable to patch A9(X) 16.x iBSS and iBEC with current iBoot64Patcher, will create 16.4 ramdisk with pre-made iBSS.img4 and iBEC.img4"
    sleep 2
    ipswurl=$(curl -sL "https://api.ipsw.me/v4/device/$deviceid?type=ipsw" | "$bin"/jq '.firmwares | .[] | select(.version=="'16.4'")' | "$bin"/jq -s '.[0] | .url' --raw-output)
else
    ipswurl=$(curl -sL "https://api.ipsw.me/v4/device/$deviceid?type=ipsw" | "$bin"/jq '.firmwares | .[] | select(.version=="'$version'")' | "$bin"/jq -s '.[0] | .url' --raw-output)
fi

# ===== 检查是否已存在同 ECID + version 的 ramdisk =====
SAVE_DIR="sshramdisk/${ecid}-${deviceid}-${version}"
if [ -d "$SAVE_DIR" ]; then
    if [ "$force_build" = "1" ]; then
        echo_text "Force rebuild: removing $SAVE_DIR"
        rm -rf "$SAVE_DIR"
    else
        echo_text "Found existing ramdisk: $SAVE_DIR"
        echo_text "Skipping build (use --force-build to rebuild)"
        echo_text "Jumping to boot branch (device must be in DFU mode)..."
        exec bash "$0" boot "$(basename "$SAVE_DIR")"
    fi
fi

# ===== 移植自 LIK：设备代际 + 平台推导（用于 -J 条件）=====
device_proc=0
case "$check" in
    0x8960)                   device_proc=7 ;;
    0x7000|0x7001)            device_proc=8 ;;
    0x8000|0x8001|0x8003)     device_proc=9 ;;
    0x8010|0x8011)            device_proc=10 ;;
    0x8015)                   device_proc=11 ;;
esac

device_model="${replace%ap}"
target_vers_maj=$major
target_vers_min=$minor

platform=$(uname -s | tr '[:upper:]' '[:lower:]')
[ "$platform" = "darwin" ] && platform="macos"

echo_text "device_proc=$device_proc platform=$platform major=$major"

# ===== 关键改动 1：清工作区，但保留已保存的 ramdisk 子目录 =====
rm -rf work 12rd; mkdir -p work sshramdisk
find sshramdisk -maxdepth 1 -type f -delete 2>/dev/null || true

# ===== IM4M：优先从 resources/im4m/ 读现成的，失败回退到 shsh 提取 =====
IM4M_FILE="$DIR/resources/im4m/IM4M_${check}"

if [ -f "$IM4M_FILE" ]; then
    cp -v "$IM4M_FILE" work/IM4M
    echo_text "Using prebuilt IM4M: $(basename "$IM4M_FILE") (CPID=${check})"
else
    if [ -f "resources/shsh/${check}.shsh" ]; then
        echo_warn "Prebuilt IM4M not found at $IM4M_FILE, falling back to shsh extraction"
        "$bin"/img4tool -e -s "resources/shsh/${check}.shsh" -m work/IM4M || {
            echo_error "Failed to extract IM4M from resources/shsh/${check}.shsh"
            exit 1
        }
        echo_text "Extracted IM4M from resources/shsh/${check}.shsh"
    else
        echo_error "No IM4M available for CPID=${check}"
        echo_error "Place the IM4M file at: $IM4M_FILE"
        echo_error "Or place the shsh at: $DIR/resources/shsh/${check}.shsh"
        exit 1
    fi
fi

if [ ! -s work/IM4M ]; then
    echo_error "work/IM4M is empty after IM4M preparation"
    exit 1
fi
echo "$version" > sshramdisk/version.txt
touch sshramdisk/"$replace"
cd work

"$bin"/pzb -g BuildManifest.plist "$ipswurl"
"$bin"/pzb -g "$(awk "/""${replace}""/{x=1}x&&/iBSS[.]/{print;exit}" BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" "$ipswurl"
"$bin"/pzb -g "$(awk "/""${replace}""/{x=1}x&&/iBEC[.]/{print;exit}" BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" "$ipswurl"
if [[ "$iboot_only" == '0' ]]; then
    "$bin"/pzb -g "$(awk "/""${replace}""/{x=1}x&&/DeviceTree[.]/{print;exit}" BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" "$ipswurl"

    if [ "$major" -ge 16 ]; then
        "$bin"/pzb -g "$(awk "/""${replace}""/{x=1}x&&/sep-firmware[.]/{print;exit}" BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" "$ipswurl"
    fi

    if [ "$(uname)" = 'Darwin' ]; then
        if [ "$major" -lt 12 ]; then
        :
        else
        "$bin"/pzb -g Firmware/"$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)".trustcache "$ipswurl"
        fi
    else
        if [ "$major" -lt 12 ]; then
        :
        else
        "$bin"/pzb -g Firmware/"$("$bin"/PlistBuddy BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')".trustcache "$ipswurl"
        fi
    fi

    "$bin"/pzb -g "$(awk "/""${replace}""/{x=1}x&&/kernelcache.release/{print;exit}" BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" "$ipswurl"

    if [ "$(uname)" = 'Darwin' ]; then
        "$bin"/pzb -g "$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)" "$ipswurl"
    else
        "$bin"/pzb -g "$("$bin"/PlistBuddy BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')" "$ipswurl"
    fi
fi

cd ..
# ===== 修改 5：在线获取固件密钥（Legacy-iOS-Kit-Keys），失败时回退 resources/ivkey =====

fwkey_build=""
if command -v curl >/dev/null && command -v "$bin"/jq >/dev/null; then
    fwkey_build=$(curl -sL "https://api.ipsw.me/v4/device/${deviceid}?type=ipsw" \
        | "$bin"/jq -r --arg ver "$version" '.firmwares[] | select(.version == $ver) | .buildid' 2>/dev/null | head -1)
fi

fwkey_json=""
if [ -n "$fwkey_build" ] && [ "$fwkey_build" != "null" ]; then
    fwkey_json=$(fwkey_get "$deviceid" "$fwkey_build") || true
fi

board_prefix="${replace%ap}"
if [ -n "$fwkey_json" ]; then
    ibss_ivkey=$(fwkey_ivkey "$fwkey_json" "iBSS" "$board_prefix")
    ibec_ivkey=$(fwkey_ivkey "$fwkey_json" "iBEC" "$board_prefix")
    kernelcache_ivkey=$(fwkey_ivkey "$fwkey_json" "Kernelcache" "")
    devicetree_ivkey=$(fwkey_ivkey "$fwkey_json" "DeviceTree" "")
    restoreramdisk_ivkey=$(fwkey_ivkey "$fwkey_json" "RestoreRamdisk" "")
fi

if [ -z "$ibss_ivkey" ] || [ -z "$ibec_ivkey" ]; then
    echo_warn "Online keys incomplete (build: ${fwkey_build:-unknown}), falling back to resources/ivkey"
    ibss_ivkey="$(sed -n "s/^${replace}_${version}_iBSS=\"\([^\"]*\)\"$/\1/p" resources/ivkey 2>/dev/null)"
    ibec_ivkey="$(sed -n "s/^${replace}_${version}_iBEC=\"\([^\"]*\)\"$/\1/p" resources/ivkey 2>/dev/null)"
    [ -z "$kernelcache_ivkey" ] && kernelcache_ivkey="$(sed -n "s/^${replace}_${version}_Kernelcache=\"\([^\"]*\)\"$/\1/p" resources/ivkey 2>/dev/null)"
    [ -z "$devicetree_ivkey" ] && devicetree_ivkey="$(sed -n "s/^${replace}_${version}_DeviceTree=\"\([^\"]*\)\"$/\1/p" resources/ivkey 2>/dev/null)"
    [ -z "$restoreramdisk_ivkey" ] && restoreramdisk_ivkey="$(sed -n "s/^${replace}_${version}_RestoreRamdisk=\"\([^\"]*\)\"$/\1/p" resources/ivkey 2>/dev/null)"
fi

if [ -z "$ibss_ivkey" ] || [ -z "$ibec_ivkey" ]; then
    echo_error "No iBSS/iBEC keys for ${deviceid} ${version} (build: ${fwkey_build:-unknown})"
    echo_error "Check Legacy-iOS-Kit-Keys for this build, or add to resources/ivkey:"
    echo_error "  ${replace}_${version}_iBSS=\"<IV+KEY>\""
    echo_error "  ${replace}_${version}_iBEC=\"<IV+KEY>\""
    exit 1
fi
echo_text "iBSS/iBEC keys loaded (build: ${fwkey_build:-local ivkey})"

"$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/iBSS[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]dfu[/]//')" -o work/iBSS.dec -k "$ibss_ivkey"
"$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/iBEC[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]dfu[/]//')" -o work/iBEC.dec -k "$ibec_ivkey"

if [ ! -s work/iBSS.dec ] || [ ! -s work/iBEC.dec ]; then
    echo_error "Failed to decrypt iBSS/iBEC (img4 -k produced no output)"
    echo_error "ibss_ivkey length: ${#ibss_ivkey}, ibec_ivkey length: ${#ibec_ivkey}"
    exit 1
fi

if ([ "$major" -eq 10 ] && [ "$minor" -lt 3 ] || [ "$major" -lt 10 ]) \
   || ([ "$major" -le 12 ] && ([ "$deviceid" = 'iPad6,3' ] || [ "$deviceid" = 'iPad6,4' ] || [ "$deviceid" = 'iPad6,7' ] || [ "$deviceid" = 'iPad6,8' ] || [ "$deviceid" = 'iPad6,11' ] || [ "$deviceid" = 'iPad6,12' ])); then
    # kairos（iOS <10 / 10.0-10.2 / A9(X) 到 12.x）
    "$bin"/kairos work/iBSS.dec work/iBSS.patched
    "$bin"/img4 -i work/iBSS.patched -o sshramdisk/iBSS.img4 -M work/IM4M -T ibss -A

    bootargs="rd=md0 debug=0x2014e -v wdt=-1"
    if (( device_proc <= 8 )); then
        bootargs+=" nand-enable-reformat=1 -restore"
    fi
    if [ "$major" -lt 10 ]; then
        bootargs+=" amfi=0xff cs_enforcement_disable=1"
    fi
    "$bin"/kairos work/iBEC.dec work/iBEC.patched -b "$bootargs" -n
    "$bin"/img4 -i work/iBEC.patched -o sshramdisk/iBEC.img4 -M work/IM4M -T ibec -A

elif ([ "$deviceid" = 'iPad6,3' ] || [ "$deviceid" = 'iPad6,4' ] || [ "$deviceid" = 'iPad6,7' ] || [ "$deviceid" = 'iPad6,8' ] || [ "$deviceid" = 'iPad6,11' ] || [ "$deviceid" = 'iPad6,12' ]) && [ "$major" -eq 16 ]; then
    cp -v resources/16.4/"$replace"_16.4_iBSS.img4 sshramdisk/iBSS.img4
    cp -v resources/16.4/"$replace"_16.4_iBEC.img4 sshramdisk/iBEC.img4

else
    # iBoot64Patcher（标准流程）
    "$bin"/iBoot64Patcher work/iBSS.dec work/iBSS.patched
    "$bin"/img4 -i work/iBSS.patched -o sshramdisk/iBSS.img4 -M work/IM4M -T ibss -A

    bootargs="rd=md0 debug=0x2014e -v wdt=-1"
    if (( device_proc <= 8 )); then
        bootargs+=" nand-enable-reformat=1 -restore"
    fi
    "$bin"/iBoot64Patcher work/iBEC.dec work/iBEC.patched -b "$bootargs"
    "$bin"/img4 -i work/iBEC.patched -o sshramdisk/iBEC.img4 -M work/IM4M -T ibec -A
fi

if [[ "$iboot_only" == '0' ]]; then
    if [ "$major" -lt 10 ]; then
        if [ -z "$kernelcache_ivkey" ]; then
            echo_error "Kernelcache ivkey missing in resources/ivkey (needed for iOS < 10)"
            echo_error "Add: ${replace}_${version}_Kernelcache=\"<IV+KEY>\""
            exit 1
        fi
        "$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/kernelcache.release/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" -o work/kernelcache.im4p -k "$kernelcache_ivkey" -D
        "$bin"/img4 -i work/kernelcache.im4p -o sshramdisk/kernelcache.img4 -M work/IM4M -T rkrn
    else
        "$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/kernelcache.release/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" -o work/kcache.raw
        "$bin"/KPlooshFinder work/kcache.raw work/kcache.patched
        "$bin"/kerneldiff work/kcache.raw work/kcache.patched work/kc.bpatch

        # -J 只对 A10+ 必要；A9 及以下（含 Linux 上的 iPad 5）不需要
        # LIK 原条件里的 "linux && iOS>=14" 过宽，会让 A9 在 Linux 上触发
        # img4 `cannot set convert`（kernelcache 本身未被 LZFSE 压缩过，无需重压）
        img4_j_flag=""
        if (( device_proc >= 10 )); then
            img4_j_flag="-J"
        fi
        echo_text "kernelcache -J flag: ${img4_j_flag:-none}"

        "$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/kernelcache.release/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" -o sshramdisk/kernelcache.img4 -M work/IM4M -T rkrn -P work/kc.bpatch $img4_j_flag
    fi

    if [ "$major" -eq 10 ] && [ "$minor" -lt 3 ]; then
        "$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/DeviceTree[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' | cut -d\> -f2 | cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]all_flash[.].*[.]production[/]//')" -o sshramdisk/devicetree.img4 -M work/IM4M -T rdtr
    elif [ "$major" -lt 10 ]; then
        if [ -z "$devicetree_ivkey" ]; then
            echo_error "DeviceTree ivkey missing in resources/ivkey (needed for iOS < 10)"
            echo_error "Add: ${replace}_${version}_DeviceTree=\"<IV+KEY>\""
            exit 1
        fi
        "$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/DeviceTree[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' | cut -d\> -f2 | cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]all_flash[.].*[.]production[/]//')" -o work/dtree.raw -k "$devicetree_ivkey"
        "$bin"/img4 -i work/dtree.raw -o sshramdisk/devicetree.img4 -A -M work/IM4M -T rdtr
    else
        "$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/DeviceTree[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]//')" -o sshramdisk/devicetree.img4 -M work/IM4M -T rdtr
    fi

    if [ "$major" -ge 16 ]; then
        "$bin"/img4 -i work/"$(awk "/""${replace}""/{x=1}x&&/sep-firmware[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]//')" -o sshramdisk/sep-firmware.img4 -M work/IM4M -T rsep
    fi

    if [ "$(uname)" = 'Darwin' ]; then
        if [ "$major" -ge 12 ]; then
            "$bin"/img4 -i work/"$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)".trustcache -o sshramdisk/trustcache.img4 -M work/IM4M -T rtsc
        fi
        if [ "$major" -lt 10 ]; then
            if [ -z "$restoreramdisk_ivkey" ]; then
                echo_error "RestoreRamDisk ivkey missing in resources/ivkey (needed for iOS < 10)"
                exit 1
            fi
            "$bin"/img4 -i work/"$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)" -o work/ramdisk.dmg -k "$restoreramdisk_ivkey"
        else
            "$bin"/img4 -i work/"$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)" -o work/ramdisk.dmg
        fi
    else
        if [ "$major" -ge 12 ]; then
            "$bin"/img4 -i work/"$("$bin"/PlistBuddy work/BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')".trustcache -o sshramdisk/trustcache.img4 -M work/IM4M -T rtsc
        fi
        if [ "$major" -lt 10 ]; then
            if [ -z "$restoreramdisk_ivkey" ]; then
                echo_error "RestoreRamDisk ivkey missing in resources/ivkey (needed for iOS < 10)"
                exit 1
            fi
            "$bin"/img4 -i work/"$("$bin"/PlistBuddy work/BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')" -o work/ramdisk.dmg -k "$restoreramdisk_ivkey"
        else
            "$bin"/img4 -i work/"$("$bin"/PlistBuddy work/BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')" -o work/ramdisk.dmg
        fi
    fi

    
    # ===== Ramdisk 制作（统一 macOS/Linux，无 hdiutil）=====
    # 输入：work/ramdisk.dmg（已解密/解压的 raw image）
    # 输出：sshramdisk/ramdisk.img4（已签名 rdsk）

    # 清理历史 hdiutil 残留挂载点（仅 macOS，防止旧版本跑失败卡住）
    if [ "$(uname)" = 'Darwin' ]; then
        hdiutil detach /tmp/SSHRD -force >/dev/null 2>&1 || true
        hdiutil detach /tmp/12rd -force >/dev/null 2>&1 || true
    fi

    # --- 选择工具与初始 grow 大小 ---
    rd_tool="$bin/hfsplus"
    if [ "$major" -gt 16 ] || { [ "$major" -eq 16 ] && [ "$minor" -ge 1 ]; }; then
        rd_tool="$bin/apfs-tool"
    fi

    rd_grow=140000000
    if [ "$major" -eq 7 ] || [ "$major" -eq 8 ]; then
        rd_grow=50000000
    fi
    _cur_size=$(stat -f%z work/ramdisk.dmg 2>/dev/null || stat -c%s work/ramdisk.dmg 2>/dev/null || echo 0)
    if [ "$_cur_size" -gt 0 ] && [ "$rd_grow" -le "$_cur_size" ]; then
        rd_grow=$((_cur_size + 100000000))
    fi
    unset _cur_size

    # --- 选择主 SSH tar（ATV/T2 优先，其次 7/8 的 iram，最后 ssh64）---
    sshtar_src="resources/sshtars/ssh64.tar"
    if [ "$replace" = 'j42dap' ]; then
        sshtar_src="resources/sshtars/atvssh.tar"
    elif [ "$check" = '0x8012' ]; then
        sshtar_src="resources/sshtars/t2ssh.tar"
    elif [ "$major" -eq 7 ] || [ "$major" -eq 8 ]; then
        sshtar_src="resources/sshtars/iram.tar"
    fi

    # --- 确保 tar 存在（.tar.gz 自动解压，用 gzip -dc 兼容 macOS 无 -k）---
    if [ ! -f "$sshtar_src" ]; then
        if [ -f "${sshtar_src}.gz" ]; then
            echo_text "Decompressing ${sshtar_src}.gz"
            gzip -dc "${sshtar_src}.gz" > "$sshtar_src"
        else
            echo_error "Missing $sshtar_src (and ${sshtar_src}.gz)"
            exit 1
        fi
    fi

    # --- iOS < 12：预提取 libiconv / libcharset（只做一次，存入 12rd/）---
    libiconv_local=""
    libcharset_local=""
    if [ "$major" -lt 12 ]; then
        echo_text "Preparing libiconv/libcharset from iOS 12.0 ramdisk"
        mkdir -p 12rd
        if ! (
            cd 12rd || exit 1
            ipswurl12=$(curl -sL "https://api.ipsw.me/v4/device/${deviceid}?type=ipsw" \
                | "$bin"/jq -r '.firmwares[] | select(.version=="12.0") | .url' | head -1)
            if [ -z "$ipswurl12" ] || [ "$ipswurl12" = "null" ]; then
                echo_error "Cannot fetch iOS 12.0 IPSW URL for ${deviceid}"
                exit 1
            fi
            "$bin"/pzb -g BuildManifest.plist "$ipswurl12"
            if [ "$(uname)" = 'Darwin' ]; then
                rdpath=$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - BuildManifest.plist | grep '<string>' | cut -d\> -f2 | cut -d\< -f1 | head -1)
            else
                rdpath=$("$bin"/PlistBuddy BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | tr -d '"')
            fi
            if [ -z "$rdpath" ]; then
                echo_error "Cannot read RestoreRamDisk path from iOS 12.0 BuildManifest"
                exit 1
            fi
            "$bin"/pzb -g "$rdpath" "$ipswurl12"
            "$bin"/img4 -i "$rdpath" -o ramdisk12.dmg
            "$bin"/hfsplus ramdisk12.dmg extract usr/lib/libiconv.2.dylib libiconv.2.dylib
            "$bin"/hfsplus ramdisk12.dmg extract usr/lib/libcharset.1.dylib libcharset.1.dylib
            [ -f libiconv.2.dylib ] && [ -f libcharset.1.dylib ]
        ); then
            rm -rf 12rd
            echo_error "Failed to extract libiconv/libcharset from iOS 12.0 ramdisk"
            exit 1
        fi
        libiconv_local="12rd/libiconv.2.dylib"
        libcharset_local="12rd/libcharset.1.dylib"
    fi

    echo_text "Injecting $(basename "$sshtar_src") into ramdisk (tool: $(basename "$rd_tool"))"
    go=1
    grow_unsupported=0
    while [ "$go" -ne 0 ]; do
        cp -v work/ramdisk.dmg work/temprd

        if [ "$grow_unsupported" = "0" ]; then
            echo_text "Growing to ${rd_grow} bytes"
            if ! "$rd_tool" work/temprd grow "$rd_grow" 2>work/grow.err; then
                cat work/grow.err
                if grep -qi 'unsupported feature' work/grow.err; then
                    echo_warn "apfs-tool grow: unsupported feature, injecting without grow"
                    grow_unsupported=1
                else
                    echo_warn "Grow failed at ${rd_grow}, retry with +10MB"
                    rd_grow=$((rd_grow + 10000000))
                fi
                continue
            fi
        fi

        go=0

        # <12 必须先注入 libiconv（在 grow 之后才有空间）
        if [ -n "$libiconv_local" ]; then
            echo_text "Injecting libiconv.2.dylib"
            if ! "$rd_tool" work/temprd add "$libiconv_local" usr/lib/libiconv.2.dylib; then
                go=1
            fi
            if [ "$go" -eq 0 ]; then
                echo_text "Injecting libcharset.1.dylib"
                if ! "$rd_tool" work/temprd add "$libcharset_local" usr/lib/libcharset.1.dylib; then
                    go=1
                fi
            fi
        fi

        # 主 SSH tar
        if [ "$go" -eq 0 ]; then
            echo_text "Untarring $(basename "$sshtar_src")"
            if ! "$rd_tool" work/temprd untar "$sshtar_src"; then
                go=1
            fi
        fi

        # sbplist.tar（所有设备都注入，小体积，失败一并重试）
        if [ "$go" -eq 0 ] && [ -f resources/sshtars/sbplist.tar ]; then
            echo_text "Injecting sbplist.tar"
            if ! "$rd_tool" work/temprd untar resources/sshtars/sbplist.tar; then
                go=1
            fi
        fi

        if [ "$go" -ne 0 ]; then
            if [ "$grow_unsupported" = "1" ]; then
                echo_error "Inject failed without grow (apfs-tool grow unsupported, container too small)"
                echo_error "Update apfs-tool to a version supporting iOS $major.$minor APFS, or use macOS hdiutil path"
                exit 1
            fi
            echo_warn "Injection failed at grow=${rd_grow}, +10MB retry"
            rd_grow=$((rd_grow + 10000000))
        fi
    done
    mv -v work/temprd work/ramdisk.dmg
    rm -rf 12rd

    # --- 7/8：标记 44 端口 ---
    if [ "$major" -eq 7 ] || [ "$major" -eq 8 ]; then
        touch sshramdisk/device_port_44
    fi

    # --- 签名 rdsk ---
    echo_text "Signing ramdisk.img4 (rdsk)"
    "$bin"/img4 -i work/ramdisk.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -T rdsk -A
    if [ "$(uname)" = 'Darwin' ]; then
        if [ "$major" -eq 16 ] && [ "$minor" -ge 1 ] || [ "$major" -gt 16 ]; then
            "$bin"/img4 -i work/ramdisk1.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -T rdsk -A
        else
            "$bin"/img4 -i work/ramdisk.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -T rdsk -A
        fi
    else
        "$bin"/img4 -i work/ramdisk.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -T rdsk -A
    fi


    # ===== 关键改动 2：统一把 sshramdisk/ 根目录下所有文件移到 <ECID>-<Device>-<Version>/ =====
    mkdir -p "$SAVE_DIR"
    for f in sshramdisk/*; do
        [ -f "$f" ] && mv "$f" "$SAVE_DIR/"
    done

    echo_text "Finished! Ramdisk saved to: $SAVE_DIR"
    rm -rf work
else
    echo_text "Successfully saved iBoot components."
fi