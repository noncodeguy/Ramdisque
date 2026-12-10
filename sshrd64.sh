#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 1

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
bin="$SCRIPT_DIR/bin"
os=$(uname)
osarch=$(uname -m)
img4="$bin/img4"

setimg4() {
if [[ "$os" == 'Darwin' ]]; then
    if [[ "$osarch" == 'x86_64' ]]; then
        img4="$bin/img4_x86"
    elif [[ "$osarch" == 'arm64' ]]; then
        img4="$bin/img4_arm"
    else
        echo "Cannot detect host architecture."
        exit 1
    fi
fi
}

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
SSH_CMD=("$bin/sshpass" -p "alpine" ssh -T -o HostKeyAlgorithms=+ssh-rsa -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p 2222 root@localhost)
SCP_CMD=("$bin/sshpass" -p "alpine" scp -p -P 2222 -o HostKeyAlgorithms=+ssh-rsa -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)

ERR_HANDLER () {
    [ $? -eq 0 ] && exit
    echo_error "An error occurred"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
}

# ===== 设备节点探测 =====
# 优先从 mount 输出反查（mount_filesystems 已挂载，最可靠），
# 其次按"新→旧"顺序 test -e 候选。

nr_detect_system_partition() {
    "${SSH_CMD[@]}" '
        dev=$(mount 2>/dev/null | awk "/on \/mnt1 / {print \$1; exit}")
        if [ -z "$dev" ]; then
            for c in /dev/disk1s1 /dev/disk0s1s1 /dev/disk0s1; do
                [ -e "$c" ] && dev="$c" && break
            done
        fi
        echo "$dev"
    ' | tr -d '\r'
}

nr_detect_data_partition() {
    "${SSH_CMD[@]}" '
        dev=$(mount 2>/dev/null | awk "/on \/mnt2 / {print \$1; exit}")
        if [ -z "$dev" ]; then
            for c in /dev/disk1s2 /dev/disk0s1s2 /dev/disk0s2s1 /dev/disk0s2; do
                [ -e "$c" ] && dev="$c" && break
            done
        fi
        echo "$dev"
    ' | tr -d '\r'
}

nr_detect_blob_device() {
    "${SSH_CMD[@]}" '
        for c in /dev/rdisk2 /dev/rdisk1 /dev/rdisk0; do
            [ -e "$c" ] && echo "$c" && break
        done
    ' | tr -d '\r'
}

device_send_rdtar() {
    echo_text "Sending and extracting $1"
    if [[ $2 == "gz" ]]; then
        gzip -dc "$1.gz" | "${SSH_CMD[@]}" "tar -xvf - -C /mnt1"
        return
    fi
    cat "$1" | "${SSH_CMD[@]}" "tar -xvf - -C /mnt1"
}

file_extract() {
    local archive="$1"
    local dest="$2"
    local arr=()

    if [[ "$os" == "Darwin" ]]; then
        arr+=("-xzvf" "$archive")
        [[ -n $dest ]] && arr+=("-C" "$dest")
    else
        arr+=("-o" "$archive")
        [[ -n $dest ]] && arr+=("-d" "$dest")
    fi

    if [[ $3 == "exclude" ]]; then
        shift 3
        if [[ "$platform" != "Darwin" ]]; then
            arr+=("-x")
        fi
        for exclude in "$@"; do
            if [[ "$os" == 'Darwin' ]]; then
                arr+=("--exclude=$exclude")
            else
                arr+=("$exclude")
            fi
        done
    fi

    if [[ "$os" == 'Darwin' ]]; then
        tar "${arr[@]}"
    else
        unzip "${arr[@]}"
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

# ===== 设备信息检测函数 =====
get_info_from_normal() {
    if "$bin"/ideviceinfo -s > /dev/null 2>&1; then
        deviceid=$("$bin"/ideviceinfo -s -k ProductType) || return 1
        ecid=$("$bin"/ideviceinfo -s -k UniqueChipID) || return 1
        case $deviceid in
            iPhone6,1|iPhone6,2) check="0x8960"; replace="n51ap";;
            iPad4,1|iPad4,2|iPad4,3) check="0x8960"; replace="j71ap";;
            iPad4,4|iPad4,5|iPad4,6) check="0x8960"; replace="j85ap";;
            iPad4,7|iPad4,8|iPad4,9) check="0x8960"; replace="j85map";;
            iPhone7,1) check="0x7000"; replace="n56ap";;
            iPhone7,2) check="0x7000"; replace="n61ap";;
            iPad5,1|iPad5,2) check="0x7000"; replace="j96ap";;
            iPad5,3|iPad5,4) check="0x7001"; replace="j81ap";;
            iPhone8,1) check="0x8000"; replace="n71ap";;
            iPhone8,2) check="0x8000"; replace="n66ap";;
            iPhone8,4) check="0x8003"; replace="n69ap";;
            iPad6,3|iPad6,4) check="0x8001"; replace="j127ap";;
            iPad6,7|iPad6,8) check="0x8001"; replace="j98aap";;
            iPhone9,1|iPhone9,3) check="0x8010"; replace="d10ap";;
            iPhone9,2|iPhone9,4) check="0x8010"; replace="d11ap";;
            iPad6,11|iPad6,12) check="0x8000"; replace="j71sap";;
            iPhone10,1|iPhone10,4) check="0x8015"; replace="d20ap";;
            iPhone10,2|iPhone10,5) check="0x8015"; replace="d21ap";;
            iPhone10,3|iPhone10,6) check="0x8011"; replace="d22ap";;
            iPod9,1) check="0x8010"; replace="n112ap";;
            *) return 1;;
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

ver_gt() {
    local a="$1" b="$2"
    local IFS=.
    local -a va=($a) vb=($b)
    local n=${#va[@]} m=${#vb[@]}
    local max=$((n > m ? n : m))
    local i x y
    for ((i = 0; i < max; i++)); do
        x=${va[i]:-0}; y=${vb[i]:-0}
        if ((10#$x > 10#$y)); then return 0; fi
        if ((10#$x < 10#$y)); then return 1; fi
    done
    return 1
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

ver_le() {
    local IFS=.
    local i
    local -a v1=($1) v2=($2)
    for ((i=${#v1[@]}; i<${#v2[@]}; i++)); do v1[i]=0; done
    for ((i=0; i<${#v1[@]}; i++)); do
        [[ -z "${v2[i]}" ]] && v2[i]=0
        if ((10#${v1[i]} > 10#${v2[i]})); then return 1; fi
        if ((10#${v1[i]} < 10#${v2[i]})); then return 0; fi
    done
    return 0
}

# ===== help =====
if [ "$version" = "-h" ] || [ "$version" = "--help" ] || [ "$version" = "help" ]; then
    echo_text "Basic usage:"
    echo_code "./sshrd64 <version>        # build ramdisk (skip if already exists)"
    echo_code "./sshrd64 <version> --force-build   # force rebuild"
    echo_code "./sshrd64                  # auto-detect device AND version (normal mode only)"
    echo_code "./sshrd64 boot <folder>    # boot a saved ramdisk"
    echo_code "./sshrd64 ssh              # ssh into booted ramdisk"
    echo_code "./sshrd64 clean [folder|all]"
    exit 0
fi

if [ ! -e resources/sshtars/ssh64.tar ] && [ "$(uname)" = 'Linux' ]; then
    gzip -d -k resources/sshtars/ssh64.tar.gz
    gzip -d -k resources/sshtars/t2ssh.tar.gz
    gzip -d -k resources/sshtars/atvssh.tar.gz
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
elif [ "$1" = 'jailbreak' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &

    vers=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    build=$("${SSH_CMD[@]}" "sw_vers -buildVersion" | tr -d '\r')
    device_type=$("${SSH_CMD[@]}" \
        'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' \
        | tr -d '\r')
    vers_maj=${vers%%.*}

    printf '[DEBUG] vers=%s build=%s device_type=%s\n' "$vers" "$build" "$device_type" >&2

    # ===== 完整机型 → model / proc =====
    case $device_type in
        # === S5L8900 系列 (proc=1) ===
        iPhone1,1) model="m68ap"; proc="1" ;;
        iPhone1,2) model="n82ap"; proc="1" ;;
        iPod1,1)   model="n45ap"; proc="1" ;;

        # === S5L8720 / 8920 / 8922 / A4 系列 (proc=4) ===
        iPhone2,1) model="n88ap"; proc="4" ;;
        iPhone3,1) model="n90ap"; proc="4" ;;
        iPhone3,2) model="n90bap"; proc="4" ;;
        iPhone3,3) model="n92ap"; proc="4" ;;
        iPhone4,1) model="n94ap"; proc="4" ;;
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
        iPod5,1) model="n78ap";  proc="5" ;;

        # === A6 / A6X 系列 (proc=6) ===
        iPhone5,1) model="n41ap"; proc="6" ;;
        iPhone5,2) model="n42ap"; proc="6" ;;
        iPhone5,3) model="n48ap"; proc="6" ;;
        iPhone5,4) model="n49ap"; proc="6" ;;
        iPad3,4)   model="p101ap"; proc="6" ;;
        iPad3,5)   model="p102ap"; proc="6" ;;
        iPad3,6)   model="p103ap"; proc="6" ;;

        *) echo_error "Device '${device_type}' is not supported."; exit 1 ;;
    esac

    # ===== 版本兼容性警告 =====
    echo_text "Checking if your device and version is supported..."
    echo_text "Please read the message below:"
    if [[ $proc == 1 ]]; then
        echo_warn "If you jailbreak with this option (ramdisk method), you will not be able to Bootlace (a tool for dualbooting Android on legacy devices) or other similar tools."
        echo_warn "You might have to use Custom IPSW method to jailbreak if you want to use Bootlace."
    elif [[ $proc == 6 && "$(uname)" = 'Linux' ]]; then
        echo_text "* Note: It would be better to jailbreak using sideload or custom IPSW methods for A6 devices on Linux."
    fi
    if [[ $proc == 1 && $vers == "4.2.1" ]] ||
       [[ $device_type == "iPod3,1" && $vers_maj == 6 ]] ||
       [[ $device_type == "iPod4,1" && $vers_maj == 7 ]]; then
        echo_warn "Jailbreaking using the ramdisk method is not supported for the $device_type on iOS $vers."
        sleep 2
    fi
    if [[ $vers_maj == 7 ]]; then
        echo_warn "You will encounter issues when jailbreaking 7.x with ramdisk method, particularly baseband issues."
        sleep 2
    fi
    if [[ $proc == 5 || $proc == 6 ]]; then
        case $vers in
            6.1.[3456] )
                echo_text "* For this version, Aquila on Windows/Mac can also be used instead of this option."
                echo_text "* https://ios.cfw.guide/installing-aquila/"
                echo_text "* Sideloading aquila-app is also an option, especially if on Linux."
                echo_text "* https://github.com/LukeZGD/aquila-app"
            ;;
        esac
        if [[ "$(uname)" = 'Linux' ]]; then
            case $vers in
                [689].* | 10.* ) echo_text "* Note: If you need to sideload, you can use Legacy iOS Kit's \"Sideload IPA\" option.";;
            esac
        fi
    fi
    case $vers in
        7.0* )
            echo_text "* For this version, use Aquila on Windows/Mac to jailbreak your device."
            echo_text "* https://ios.cfw.guide/installing-aquila/"
            echo_text "* Sideloading EverPwnage is also an option, especially if on Linux."
            echo_text "* https://github.com/LukeZGD/EverPwnage"
            sleep 5
        ;;
        10.* )
            echo_text "* For this version, use socket to jailbreak your device."
            echo_text "* https://github.com/staturnzz/socket"
            read -r -p "Press Enter to continue..." _dummy
            exit 0
        ;;
        [7654]* | 3.2* | 3.1.3 )
            if [[ $device_type == "iPhone2,1" && $vers == "3.1.3" ]]; then
                echo_warn "To jailbreak iOS 3.x for the 3GS, make sure your device is restored with Legacy iOS Kit's \"Restore/Downgrade\" first."
                echo_text "* If you have not done this, do not continue."
            fi
        ;;
        3.[10]* )
            if [[ $device_type == "iPhone2,1" ]]; then
                echo_warn "To jailbreak iOS 3.x for the 3GS, make sure your device is restored with Legacy iOS Kit's \"Restore/Downgrade\" first."
                echo_text "* If you have not done this, do not continue."
            else
                echo_warn "This version ($vers) is not supported for jailbreaking with ramdisk method."
                echo_text "* Supported versions are: 3.1.3 to 9.3.4"
                exit 1
            fi
        ;;
        * )
            echo_warn "This version ($vers) is not supported for jailbreaking with ramdisk method."
            echo_text "* Supported versions are: 3.1.3 to 9.3.4"
            exit 1
        ;;
    esac
    echo
    echo_text "* Before continuing, make sure that your device does not have a jailbreak yet."
    echo_text "* No data will be lost, but please back up your data just in case."
    sleep 2
    echo_text "Waiting 10s..."
    sleep 10

    # 统一用 $DIR 绝对路径，不依赖 pwd
    # ===== Jailbreak 资源：$DIR/resources 下检查/下载/解压 =====
    JB_ROOT="$SCRIPT_DIR/resources"
    JB_DIR="$JB_ROOT/jailbreak"            # tar 解压后的实际目录名（不是 jelbrek）
    JB_TAR="$JB_ROOT/jelbrek.tar.xz"

    if [ ! -d "$JB_DIR" ]; then
        echo_text "Getting jailbreak resources..."
        mkdir -p "$JB_ROOT"
        curl -L --progress-bar -o "$JB_TAR" \
            "$proxy/noncodeguy/Ramdisque/main/resources/sshtars/jelbrek.tar.xz" \
            || { echo_error "download failed"; exit 1; }

        echo_text "Unzipping file..."
        tar Jxvf "$JB_TAR" -C "$JB_ROOT" \
            || { echo_error "extract failed"; exit 1; }

        rm -f "$JB_TAR"
    fi

    jb="$JB_DIR/"
    jelbrek="$JB_DIR"
    echo_text "Jailbreak resources downloaded"

    if [[ -n $("${SSH_CMD[@]}" "ls /mnt1/bin/bash 2>/dev/null") ]]; then
        case $vers in
            4.[10]* | 3.[21]* )
                echo_text "Applying launchd_use_gmalloc fix"
                "${SSH_CMD[@]}" "mkdir -p /mnt1/private/var/db; echo '' > /mnt1/private/var/db/.launchd_use_gmalloc"
            ;;
        esac
        echo_text "Mounting data partition"
        "${SSH_CMD[@]}" "mount.sh pv"
        echo_warn "Your device seems to be already jailbroken. Cannot continue jailbreaking."
        echo_text "Rebooting"
        "${SSH_CMD[@]}" "reboot"
        return
    fi

    case $vers in
        # 9.3.[56] | 10.* ) untether=1;;
        9.3.[56] ) :;;
        9.*  ) untether="everuntether.tar";;
        8.*  ) untether="daibutsu/untether.tar";;
        7.*  ) untether="aquila_7.tar";;
        6.*  ) untether="aquila_6.tar";;
        5.*  ) untether="g1lbertJB/${device_type}_${build}.tar";; # temporary measure for ios 5
        4.3* ) untether="aquila_4.tar";;
        4.2.[8761] | 4.[10]* | 3.2* | 3.1.3 )
            untether="greenpois0n/${device_type}_${build}.tar"
        ;;
        4.2.9 | 4.2.10 ) untether="aquila_4_cdma.tar";;
        3.* ) [[ $device_type == "iPhone2,1" ]] && untether=1;;
        '' )
            echo_warn "Something wrong happened. Failed to get iOS version."
            print "* Please reboot the device into normal operating mode, then perform a clean \"slide to power off\", then try again."
            "${SSH_CMD[@]}" "reboot"
            return
        ;;
    esac

    # use everuntether+jsc_untether instead of everuntether+dsc haxx for a5(x) 8.0-8.2
    if [[ $proc == 5 ]]; then
        case $vers in
            8.[012]* )
                ipsw_everuntether=1
                untether="everuntether.tar"
            ;;
        esac
    fi

    # untether var must be set by now
    if [[ -z $untether ]]; then
        echo_warn "iOS $vers is not supported for jailbreaking with ramdisk method."
        "${SSH_CMD[@]}" "reboot"
        exit
    fi
    echo_text "Nice, iOS $vers is compatible."

    if [[ $device_type == "iPhone2,1" && $vers == "4.3"* ]]; then
        otherfreeze=1
    fi

    # skip untether stuff for 3gs 3.x, kernel is patched for those
    if [[ $device_type == "iPhone2,1" && $vers == "3."* ]]; then
        :
    elif [[ $untether != 1 ]]; then
        echo_text "Sending $untether"
        "${SCP_CMD[@]}" $jb/$untether root@127.0.0.1:/mnt1
        case $vers in
            4.2.[8761] | 4.[10]* | 3.* ) untether="${device_type}_${build}.tar";; # remove folder name after sending tar
        esac

        # temporary measure for ios 5
        if [[ $vers == "5."* ]]; then
            untether="${device_type}_${build}.tar"
        fi

        # 3.1.3-4.1 untether must be extracted before data partition mount
        case $vers in
            4.[10]* | 3.2* | 3.1.3 )
                echo_text "Extracting $untether"
                "${SSH_CMD[@]}" "tar -xvf /mnt1/$untether -C /mnt1; rm /mnt1/$untether"
            ;;
        esac
    fi

    echo_text "Mounting data partition"
    case $vers in
        9.* | 10.* ) "${SSH_CMD[@]}" "/sbin/fsck_hfs -f /dev/disk0s1s2";;
    esac
    "${SSH_CMD[@]}" "mount.sh pv"

    # do stuff
    case $vers in
        [98].* ) device_send_rdtar $jb/fstab8.tar;;
        7.*    ) device_send_rdtar $jb/fstab7.tar;;
        6.*    ) device_send_rdtar $jb/fstab_rw.tar;;
        4.2.[8761] )
            echo_text "launchd to punchd"
            "${SSH_CMD[@]}" "[[ ! -e /mnt1/sbin/punchd ]] && mv /mnt1/sbin/launchd /mnt1/sbin/punchd"
        ;;
    esac
    case $vers in
        [43].* )
            echo_text "fstab"
            fstab="fstab_new" # disk0s2s1 data
            if [[ $device_type == "iPhone1,1" || $device_type == "iPhone1,2" || $device_type == "iPod1,1" || $device_type == "iPod2,1" ]]; then
                fstab="fstab_old" # disk0s2 data
            fi
           "${SCP_CMD[@]}" $jb/$fstab root@127.0.0.1:/mnt1/private/etc/fstab
        ;;
    esac

    # untether extraction
    # extract now if everuntether, later if daibutsu+dsc haxx
    case $vers in
        8.* ) 
            if [[ $ipsw_everuntether == 1 ]]; then
                echo_text "Extracting $untether"
                "${SSH_CMD[@]}" "tar -xvf /mnt1/$untether -C /mnt1; rm /mnt1/$untether"
            fi
        ;;
        4.[10]* | 3.* ) :;; # already extracted
        * )
            if [[ $untether != 1 ]]; then
                echo_text "Extracting $untether"
                "${SSH_CMD[@]}" "tar -xvf /mnt1/$untether -C /mnt1; rm /mnt1/$untether"
            fi
        ;;
    esac

    # bootstrap extraction
    if [[ $otherfreeze == 1 ]]; then
        # 4.3.x 3gs'es have little free space in rootfs. workaround: extract an older strap that takes less space
        device_send_rdtar $jb/freeze5.tar gz
    else
        device_send_rdtar $jb/freeze.tar gz
    fi
    device_send_rdtar $jb/melder.tar
    device_send_rdtar $jb/nostash.tar
    device_send_rdtar $jb/sshdeb.tar
    device_send_rdtar $jb/openssh.tar gz
    device_send_rdtar $jb/openssl.tar gz

    case $vers in
        [543]* ) device_send_rdtar $jb/cydiasubstrate5.tar;;
    esac
    case $vers in
        9.* ) device_send_rdtar $jb/launchctl.tar;;
    esac
    case $vers in
        [43].* ) :;;
        * ) device_send_rdtar $jb/LukeZGD.tar;;
    esac

    # remove patcyh except for ios 8.3+ where it's required
    case $vers in
        9.* | 8.[43]* ) :;;
        * )
            echo_text "Removing patcyh"
            "${SSH_CMD[@]}" "cd /mnt1; rm Library/MobileSubstrate/DynamicLibraries/patcyh* private/var/lib/dpkg/info/com.saurik.patcyh* usr/lib/libpatcyh.dylib"
            device_send_rdtar $jb/nopatcyh.tar
            tar -xf $jb/nopatcyh.tar
            mv private/var/lib/dpkg/status .
            cat $jb/melder.status >> status
            "${SCP_CMD[@]}" status root@127.0.0.1:/mnt1/private/var/lib/dpkg/status
        ;;
    esac

    # final setup for ios 8.x daibutsu, and/or reboot
    if [[ $vers == "8."* && $ipsw_everuntether != 1 ]] || [[ $vers == "7."* ]]; then
        echo_text "Sending daibutsu/move.sh"
        "${SCP_CMD[@]}" $jb/daibutsu/move.sh root@127.0.0.1:/mnt1
        echo_text "Moving files"
        "${SSH_CMD[@]}" "bash /mnt1/move.sh $vers; rm /mnt1/move.sh"

        if [[ $vers == "7."* ]]; then
            echo_text "Rebooting"
            "${SSH_CMD[@]}" "reboot"
        else
            untether="untether.tar"
            echo_text "Extracting $untether"
            "${SSH_CMD[@]}" "tar -xvf /mnt1/$untether -C /mnt1; rm /mnt1/$untether"
            echo_text "Running haxx_overwrite --${device_type}_${build}"
            "${SSH_CMD[@]}" "/usr/bin/haxx_overwrite --${device_type}_${build}"
        fi

    else
        echo_text "Rebooting"
        "${SSH_CMD[@]}" "reboot"
    fi
    echo_text "Cool, done and jailbroken (hopefully)"
    exit
elif [ "$1" = 'dump-blobs' ]; then
    mkdir -p userdata/shsh2
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if [ "$version" -ge 16 ]; then
        echo_text "If your device is on 16.0+, it is recommended to use Legacy iOS Kit to dump fully useful blobs (in NORMAL mode via OpenSSH, not Ramdisk), go here for more details: https://github.com/LukeZGD/Legacy-iOS-Kit/wiki/Saving-onboard-SHSH-blobs-of-current-iOS-version"
    fi
    BLOB_DEV=$(nr_detect_blob_device)
    if [ -z "$BLOB_DEV" ]; then
        echo_error "No /dev/rdisk device found on device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "Blob source: $BLOB_DEV"
    "${SSH_CMD[@]}" "cat $BLOB_DEV" | dd of=dump.raw bs=256 count=$((0x4000))
    "$bin"/img4tool --convert -s userdata/shsh2/"$(date '+%Y-%m-%d_%H-%M-%S')".shsh2 dump.raw
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    rm -f dump.raw
    echo_text "Onboard blobs dumped as userdata/shsh2/"$(date '+%Y-%m-%d_%H-%M-%S')".shsh2"
    exit
elif [ "$1" = 'reboot' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    "${SSH_CMD[@]}" "/sbin/reboot"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    echo_text "Device should now reboot"
    exit
elif [ "$1" = 'ssh' ]; then
    echo_text "For accessing device with FileZilla, note the following:"
    echo_code "Host: sftp://127.0.0.1   User: root   Password: alpine   Port: 2222"
    echo_text "Mount filesystems (make sure ramdisk version is correct): /usr/bin/mount_filesystems"
    echo_text "For 32bit ramdisks, mount.sh works fine, for usbliter8 ramdisks, mount_ich also works fine."
    echo_text "Rename system snapshot (when first time modifying /mnt1 on 11.3-14.8.1):"
    echo_code '/usr/bin/snaputil -n "$(/usr/bin/snaputil -l /mnt1)" orig-fs /mnt1'
    echo_text "Erase device without updating (9.0+):"
    echo_code "/usr/sbin/nvram oblit-inprogress=5"
    echo_text "Reboot:"
    echo_code "/sbin/reboot"
    echo_text "Remove Setup.app (up to 13.2.3 or 12.4.4; on 10.0+ the device must be erased afterwards, on 11.3+ also rename system snapshot):"
    echo_code "rm -rf /mnt1/Applications/Setup.app"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    if [ -e sshramdisk/device_port_44 ]; then
        echo_text "If stuck here, unplug and replug device, run ./sshrd ssh again"
        "$bin"/iproxy 2222 44 > /dev/null 2>&1 &
    else
        "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    fi
    ssh root@localhost -o HostKeyAlgorithms=+ssh-rsa -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p 2222 || true
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'backup-activation' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    ramdisk_major=${ramdisk_version%%.*}
    ramdisk_minor=$(echo "$ramdisk_version" | cut -d. -f2)
    if [[ "$ramdisk_major" -gt 10 ]] || [[ "$ramdisk_major" -eq 10 && "$ramdisk_minor" -ge 3 ]]; then
        if [ "$ramdisk_major" -ge 15 ]; then
            serial_number=$("${SSH_CMD[@]}" "/mnt1/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
        else
            serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
        fi
        if [ -s userdata/activation_records/$serial_number/*_record.plist ] || [ -s userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist ] || [ -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
            echo_warn "Activation files exist, proceeding will overwrite previous files"
            sleep 10
        fi
        mkdir -p userdata/activation_records/$serial_number
        if "${SSH_CMD[@]}" "test -f /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"; then
            "${SCP_CMD[@]}" "root@127.0.0.1:/mnt2/containers/Data/System/*/Library/activation_records/*_record.plist" userdata/activation_records/$serial_number > /dev/null 2>&1 || true    # Generally activation_record.plist, sometimes pod_record.plist
        else
            echo_error "activation_record.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SCP_CMD[@]}" root@127.0.0.1:/mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist userdata/activation_records/$serial_number || true
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            "${SCP_CMD[@]}" root@127.0.0.1:/mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv userdata/activation_records/$serial_number || true
            if [ ! -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
                echo_error "IC-Info.sisv is currently undownloadable, delete /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv, reboot to lock screen, this will generate a downloadable IC-Info.sisv, boot SSH ramdisk and try again"
            else
                :
            fi
        else
            echo_error "IC-Info.sisv does not exist on device"
        fi
        if [ -s userdata/activation_records/$serial_number/*_record.plist ] && [ -s userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist ] && [ -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
            echo_text "Activation files saved to userdata/activation_records/$serial_number"
        else
            echo_error "Failed to save one or more activation files, if caused by undownloadable IC-Info.sisv, follow the instruction above, otherwise make sure device is activated properly"
        fi
        
        # Obtain previous phone number from com.apple.commcenter.plist, requires plistutil installed on Linux
        "${SCP_CMD[@]}" root@127.0.0.1:/mnt2/wireless/Library/Preferences/com.apple.commcenter.plist . > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Darwin' ]; then
            /usr/bin/plutil -convert xml1 com.apple.commcenter.plist > /dev/null 2>&1 || true
        else
            plistutil -i com.apple.commcenter.plist -o com.apple.commcenter.plist > /dev/null 2>&1 || true
        fi
        cdma_network_phone_number=$(grep -A1 '<key>CDMANetworkPhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        network_phone_number=$(grep -A1 '<key>NetworkPhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        phone_number=$(grep -A1 '<key>PhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        sim_phone_number=$(grep -A1 '<key>SIMPhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        rm -f com.apple.commcenter.plist
        if [ -n "$cdma_network_phone_number" ] || [ -n "$network_phone_number" ] || [ -n "$phone_number" ] || [ -n "$sim_phone_number" ]; then
            echo_text "Possible Phone Number(s): "+$phone_number" "$network_phone_number" "$sim_phone_number" "$cdma_network_phone_number""
        fi
        
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    else
        echo_text "Detected disk is HFS+ filesystem..."
        set -- backup-activation-hfs "$@" 
    fi
elif [ "$1" = 'backup-activation-hfs' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    SYS_DEV=$(nr_detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/mount_hfs $SYS_DEV /mnt1 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    "${SCP_CMD[@]}" root@127.0.0.1:/mnt1/System/Library/CoreServices/SystemVersion.plist . || true
    if [ ! -s SystemVersion.plist ]; then
        echo_error "Failed to mount filesystems as HFS+, probably iOS 10.3+, run ./sshrd --backup-activation"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    device_build_version=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_major=$(echo "$device_version" | cut -d. -f1)
    device_minor=$(echo "$device_version" | cut -d. -f2)
    echo_text "Device Version: "$device_version" ("$device_build_version")"
    rm -f SystemVersion.plist
    if [ "$device_major" -eq 8 ] && [ "$device_minor" -le 2 ] || [ "$device_major" -eq 7 ]; then
        echo_warn "On 64-bit iOS 7.0-8.2, activation_record.plist cannot be restored through SSH ramdisk, which will cause bootloop. This means only com.apple.commcenter.device_specific_nobackup.plist and IC-Info.sisv will be restored, and the device will not be able to activate properly. Do not proceed if this is not what you expected"
        echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit..."
        sleep 10
    fi
    if [ "$device_major" -eq 10 ] && [ "$device_minor" -lt 3 ]; then
        if [ -s userdata/activation_records/$serial_number/*_record.plist ] || [ -s userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist ] || [ -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
            echo_warn "Activation files exist, proceeding will overwrite previous files"
            echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit..."
            sleep 10
        fi
        mkdir -p userdata/activation_records/$serial_number
        "${SSH_CMD[@]}" "/usr/libexec/seputil --load /mnt1/usr/standalone/firmware/sep-firmware.img4 || true"
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"; then
            "${SCP_CMD[@]}" "root@127.0.0.1:/mnt2/containers/Data/System/*/Library/activation_records/*_record.plist" userdata/activation_records/$serial_number > /dev/null 2>&1 || true
        else
            echo_error "activation_record.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SCP_CMD[@]}" root@127.0.0.1:/mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist userdata/activation_records/$serial_number || true
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            "${SCP_CMD[@]}" root@127.0.0.1:/mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv userdata/activation_records/$serial_number || true
            if [ ! -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
                echo_error "IC-Info.sisv is currently undownloadable, delete /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv, reboot to lock screen, this will generate a downloadable IC-Info.sisv, boot SSH ramdisk and try again"
            else
                :
            fi
        else
            echo_error "IC-Info.sisv does not exist on device"
        fi
        if [ -s userdata/activation_records/$serial_number/*_record.plist ] && [ -s userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist ] && [ -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
            echo_text "Activation files saved to userdata/activation_records/$serial_number"
        else
            echo_error "Failed to save one or more activation files, if caused by undownloadable IC-Info.sisv, follow the instruction above, otherwise make sure device is activated properly"
        fi
        
        # Obtain previous phone number from com.apple.commcenter.plist, requires plistutil installed on Linux
        "${SCP_CMD[@]}" root@127.0.0.1:/mnt2/wireless/Library/Preferences/com.apple.commcenter.plist . > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Darwin' ]; then
            /usr/bin/plutil -convert xml1 com.apple.commcenter.plist > /dev/null 2>&1 || true
        else
            plistutil -i com.apple.commcenter.plist -o com.apple.commcenter.plist > /dev/null 2>&1 || true
        fi
        cdma_network_phone_number=$(grep -A1 '<key>CDMANetworkPhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        network_phone_number=$(grep -A1 '<key>NetworkPhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        phone_number=$(grep -A1 '<key>PhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        sim_phone_number=$(grep -A1 '<key>SIMPhoneNumber</key>' com.apple.commcenter.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
        rm -f com.apple.commcenter.plist
        if [ -n "$cdma_network_phone_number" ] || [ -n "$network_phone_number" ] || [ -n "$phone_number" ] || [ -n "$sim_phone_number" ]; then
            echo_text "Possible Phone Number(s): "+$phone_number" "$network_phone_number" "$sim_phone_number" "$cdma_network_phone_number""
        fi
        
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 9 ] && [ "$device_minor" -eq 3 ]; then
        echo_warn "On 9.3.x activation_record.plist won't be recognized, you will need to hacktivate the device later, do not proceed if this is not what you expected"
        echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
        sleep 10
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist /mnt2/mobile/Media || true"
        else
            echo_error "activation_record.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist /mnt2/mobile/Media || true"
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv /mnt2/mobile/Media || true"
        else
            echo_error "IC-Info.sisv does not exist on device"
        fi
        "${SSH_CMD[@]}" "chmod 777 /mnt2/mobile/Media/*_record.plist /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist /mnt2/mobile/Media/IC-Info.sisv || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/*_record.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/IC-Info.sisv"; then
            echo_text "Activation files moved to /private/var/mobile/Media on device, and can be accessed at normal mode using iDescriptor"
        else
            echo_error "Failed to move one or more activation files, make sure device is activated properly"
        fi
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 9 ] && [ "$device_minor" -lt 3 ] || [ "$device_major" -eq 8 ]; then
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/mad/activation_records/*_record.plist"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/mobile/Library/mad/activation_records/*_record.plist /mnt2/mobile/Media || true"
        else
            echo_error "activation_record.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist /mnt2/mobile/Media || true"
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv /mnt2/mobile/Media || true"
        else
            echo_error "IC-Info.sisv does not exist on device"
        fi
        "${SSH_CMD[@]}" "chmod 777 /mnt2/mobile/Media/*_record.plist /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist /mnt2/mobile/Media/IC-Info.sisv || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/*_record.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/IC-Info.sisv"; then
            echo_text "Activation files moved to /private/var/mobile/Media on device, and can be accessed at normal mode using iDescriptor"
        else
            echo_error "Failed to move one or more activation files, make sure device is activated properly"
        fi
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 7 ]; then
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/root/Library/Lockdown/activation_records/*_record.plist"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/root/Library/Lockdown/activation_records/*_record.plist /mnt2/mobile/Media || true"
        else
            echo_error "activation_record.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist /mnt2/mobile/Media || true"
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist does not exist on device"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            "${SSH_CMD[@]}" "mv -v /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv /mnt2/mobile/Media || true"
        else
            echo_error "IC-Info.sisv does not exist on device"
        fi
        "${SSH_CMD[@]}" "chmod 777 /mnt2/mobile/Media/*_record.plist /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist /mnt2/mobile/Media/IC-Info.sisv || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/*_record.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/IC-Info.sisv"; then
            echo_text "Activation files moved to /private/var/mobile/Media on device, and can be accessed at normal mode using iDescriptor"
        else
            echo_error "Failed to move one or more activation files, make sure device is activated properly"
        fi
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
elif [ "$1" = 'restore-activation' ]; then
    ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    ramdisk_major=${ramdisk_version%%.*}
    ramdisk_minor=$(echo "$ramdisk_version" | cut -d. -f2)
    if [[ "$ramdisk_major" -gt 10 ]] || [[ "$ramdisk_major" -eq 10 && "$ramdisk_minor" -ge 3 ]]; then
        if [ "$(uname)" = 'Linux' ]; then
            sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
            sudo killall usbmuxd > /dev/null 2>&1 || true
            sleep .1
            sudo usbmuxd -pf > /dev/null 2>&1 &
            sleep .1
        fi
        "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
        if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
            "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
        fi
        ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion")
        ramdisk_major=${ramdisk_version%%.*}
        if [ "$ramdisk_major" -ge 15 ]; then
            serial_number=$("${SSH_CMD[@]}" "/mnt1/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
        else
            serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
        fi
        if [ ! -e userdata/activation_records/$serial_number ]; then
            echo_error "Activation files not found"
            killall iproxy > /dev/null 2>&1 || true
            if [ "$(uname)" = 'Linux' ]; then
                sudo killall usbmuxd > /dev/null 2>&1 || true
            fi
            exit
        fi
        if [ ! -s userdata/activation_records/$serial_number/*_record.plist ]; then
            echo_error "activation_record.plist not found"
        else
            "${SCP_CMD[@]}" userdata/activation_records/$serial_number/*_record.plist root@127.0.0.1:/mnt2/tmp
            "${SSH_CMD[@]}" "cd /mnt2/containers/Data/System/*/Library/internal; mkdir -p ../activation_records"
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/*_record.plist /mnt2/containers/Data/System/*/Library/activation_records"
            "${SSH_CMD[@]}" "chmod 666 /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:nobody /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"
        fi
        if [ ! -s userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist ]; then
            echo_error "com.apple.commcenter.device_specific_nobackup.plist not found"
        else
            "${SCP_CMD[@]}" userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist root@127.0.0.1:/mnt2/tmp
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/com.apple.commcenter.device_specific_nobackup.plist /mnt2/wireless/Library/Preferences"
            "${SSH_CMD[@]}" "chmod 600 /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown _wireless:_wireless /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
        fi
        if [ ! -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
            echo_error "IC-Info.sisv not found"
        else
            "${SCP_CMD[@]}" userdata/activation_records/$serial_number/IC-Info.sisv root@127.0.0.1:/mnt2/tmp
            "${SSH_CMD[@]}" "mkdir -p /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/IC-Info.sisv /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes || true"
            if "${SSH_CMD[@]}" "test -f /mnt2/tmp/IC-Info.sisv"; then
                "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/IC-Info.sisv /mnt2/mobile/Media/Downloads; mv -vf /mnt2/mobile/Media/Downloads/IC-Info.sisv /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"    # For iOS 17+
            fi
            "${SSH_CMD[@]}" "chmod 664 /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist" && "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            echo_text "Activation files restored to device"
        else
            echo_error "Failed to restore one or more activation files, please check userdata/activation_records/$serial_number folder and these paths on device:"
            echo_code "/mnt2/containers/Data/System/*/Library/activation_records/activation_record.plist (or pod_record.plist)"
            echo_code "/mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
            echo_code "/mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
        fi
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    else
        echo_text "Detected HFS+ filesystem (iOS $ramdisk_version)..."
        set -- backup-activation-hfs "$@" 
    fi
elif [ "$1" = 'restore-activation-hfs' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    SYS_DEV=$(nr_detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/mount_hfs $SYS_DEV /mnt1 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    "${SCP_CMD[@]}" root@127.0.0.1:/mnt1/System/Library/CoreServices/SystemVersion.plist . || true
    if [ ! -s SystemVersion.plist ]; then
        echo_error "Failed to mount filesystems as HFS+, probably iOS 10.3+, run ./sshrd --restore-activation"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    device_build_version=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_major=$(echo "$device_version" | cut -d. -f1)
    device_minor=$(echo "$device_version" | cut -d. -f2)
    echo_text "Device Version: "$device_version" ("$device_build_version")"
    rm -f SystemVersion.plist
    if [ "$device_major" -eq 10 ] && [ "$device_minor" -lt 3 ]; then    # On 10.0-10.2.1, /mnt2 can be properly mounted, no need to import activation files to Media folder
        if [ ! -e userdata/activation_records/$serial_number ]; then
            echo_error "Activation files not found"
            killall iproxy > /dev/null 2>&1 || true
            if [ "$(uname)" = 'Linux' ]; then
                sudo killall usbmuxd > /dev/null 2>&1 || true
            fi
            exit
        fi
        "${SSH_CMD[@]}" "/usr/libexec/seputil --load /mnt1/usr/standalone/firmware/sep-firmware.img4 || true"
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        "${SSH_CMD[@]}" "/usr/bin/plutil -key CacheExtra -key a6vjPkzcRjrsXmniFsm0dg -true /mnt2/mobile/Library/Caches/com.apple.MobileGestalt.plist"    # Automatically hacktivate due to 10.0-10.1.1 not recognizing activation_record.plist
        if [ ! -s userdata/activation_records/$serial_number/*_record.plist ]; then
            echo_error "activation_record.plist not found"
        else
            "${SCP_CMD[@]}" userdata/activation_records/$serial_number/*_record.plist root@127.0.0.1:/mnt2/tmp
            "${SSH_CMD[@]}" "cd /mnt2/containers/Data/System/*/Library/internal; mkdir -p ../activation_records"
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/*_record.plist /mnt2/containers/Data/System/*/Library/activation_records"
            "${SSH_CMD[@]}" "chmod 666 /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:nobody /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"
        fi
        if [ ! -s userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist ]; then
            echo_error "com.apple.commcenter.device_specific_nobackup.plist not found"
        else
            "${SCP_CMD[@]}" userdata/activation_records/$serial_number/com.apple.commcenter.device_specific_nobackup.plist root@127.0.0.1:/mnt2/tmp
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/com.apple.commcenter.device_specific_nobackup.plist /mnt2/wireless/Library/Preferences"
            "${SSH_CMD[@]}" "chmod 600 /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown _wireless:_wireless /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
        fi
        if [ ! -s userdata/activation_records/$serial_number/IC-Info.sisv ]; then
            echo_error "IC-Info.sisv not found"
        else
            "${SCP_CMD[@]}" userdata/activation_records/$serial_number/IC-Info.sisv root@127.0.0.1:/mnt2/tmp
            "${SSH_CMD[@]}" "mkdir -p /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/IC-Info.sisv /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "chmod 664 /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist" && "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            echo_text "Activation files restored to device"
        else
            echo_error "Failed to restore one or more activation files, please check userdata/activation_records/$serial_number folder and these paths on device:"
            echo_code "/mnt2/containers/Data/System/*/Library/activation_records/activation_record.plist (or pod_record.plist)"
            echo_code "/mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
            echo_code "/mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
        fi
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 9 ] && [ "$device_minor" -eq 3 ]; then
        echo_warn "On 9.3.x activation_record.plist won't be recognized, to hacktivate device, add key a6vjPkzcRjrsXmniFsm0dg in CacheExtra item in com.apple.MobileGestalt.plist"
        sleep 3
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/*_record.plist"; then
            "${SSH_CMD[@]}" "cd /mnt2/containers/Data/System/*/Library/internal; mkdir -p ../activation_records"
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/*_record.plist /mnt2/containers/Data/System/*/Library/activation_records"
            "${SSH_CMD[@]}" "chmod 666 /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:nobody /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"
        else
            echo_error "activation_record.plist is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist /mnt2/wireless/Library/Preferences"
            "${SSH_CMD[@]}" "chmod 600 /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown _wireless:_wireless /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/IC-Info.sisv"; then
            "${SSH_CMD[@]}" "mkdir -p /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/IC-Info.sisv /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "chmod 664 /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
        else
            echo_error "IC-Info.sisv is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist" && "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            echo_text "Activation files restored to device"
        else
            echo_error "Failed to restore one or more activation files, please import activation_record.plist, com.apple.commcenter.device_specific_nobackup.plist, IC-Info.sisv to /private/var/mobile/Media at normal mode"
        fi
        echo_warn "On 9.3.x activation_record.plist won't be recognized, to hacktivate device, add key a6vjPkzcRjrsXmniFsm0dg in CacheExtra item in com.apple.MobileGestalt.plist, you may use xplist to do this. Move the file to /mnt2/mobile/Media instead of directly downloading it"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif ([ "$device_major" -eq 8 ] && [ "$device_minor" -ge 3 ]) || ([ "$device_major" -eq 9 ] && [ "$device_minor" -lt 3 ]); then
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/*_record.plist"; then
            "${SSH_CMD[@]}" "mkdir -p /mnt2/mobile/Library/mad/activation_records"
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/*_record.plist /mnt2/mobile/Library/mad/activation_records"
            "${SSH_CMD[@]}" "chmod 666 /mnt2/mobile/Library/mad/activation_records/*_record.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:nobody /mnt2/mobile/Library/mad/activation_records/*_record.plist"
        else
            echo_error "activation_record.plist is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist /mnt2/wireless/Library/Preferences"
            "${SSH_CMD[@]}" "chmod 600 /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown _wireless:_wireless /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/IC-Info.sisv"; then
            "${SSH_CMD[@]}" "mkdir -p /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/IC-Info.sisv /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "chmod 664 /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
        else
            echo_error "IC-Info.sisv is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/mad/activation_records/*_record.plist" && "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            echo_text "Activation files restored to device"
        else
            echo_error "Failed to restore one or more activation files, please import activation_record.plist, com.apple.commcenter.device_specific_nobackup.plist, IC-Info.sisv to /private/var/mobile/Media at normal mode"
        fi
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 8 ] && [ "$device_minor" -lt 3 ] || [ "$device_major" -eq 7 ]; then
        echo_warn "Restoring activation_record.plist through SSH ramdisk is not supported on 64-bit iOS 7.0-8.2, which will cause bootloop, and DO NOT do this manually! Only com.apple.commcenter.device_specific_nobackup.plist and IC-Info.sisv will be restored"
        echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
        sleep 10
        DATA_DEV=$(nr_detect_data_partition)
        [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
        echo_text "Data partition: $DATA_DEV"
        "${SSH_CMD[@]}" "/sbin/mount_hfs $DATA_DEV /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist"; then
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/com.apple.commcenter.device_specific_nobackup.plist /mnt2/wireless/Library/Preferences"
            "${SSH_CMD[@]}" "chmod 600 /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
            "${SSH_CMD[@]}" "/usr/sbin/chown _wireless:_wireless /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
        else
            echo_error "com.apple.commcenter.device_specific_nobackup.plist is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/mobile/Media/IC-Info.sisv"; then
            "${SSH_CMD[@]}" "mkdir -p /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Media/IC-Info.sisv /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes"
            "${SSH_CMD[@]}" "chmod 664 /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
            "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
        else
            echo_error "IC-Info.sisv is not found in /mnt2/mobile/Media"
        fi
        if "${SSH_CMD[@]}" "test -f /mnt2/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist" && "${SSH_CMD[@]}" "test -f /mnt2/mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"; then
            echo_text "com.apple.commcenter.device_specific_nobackup.plist and IC-Info.sisv restored to device"
        else
            echo_error "Failed to restore one or more activation files, please import com.apple.commcenter.device_specific_nobackup.plist and IC-Info.sisv to /private/var/mobile/Media at normal mode"
        fi
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
elif [ "$1" = 'dump-nand' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    mkdir -p userdata/disk
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ -s userdata/disk/disk0_$serial_number.gz ]; then
        echo_error "File exists, please rename or remove userdata/disk/disk0_$serial_number.gz first"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Dumping /dev/disk0, this will take a long time"
    "${SSH_CMD[@]}" "dd if=/dev/disk0 bs=64k | gzip -1 -" | dd of=userdata/disk/disk0_$serial_number.gz bs=64k
    echo_text "/dev/disk0 dumped as userdata/disk/disk0_$serial_number.gz"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'restore-nand' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ ! -s userdata/disk/disk0_$serial_number.gz ]; then
        echo_error "userdata/disk/disk0_$serial_number.gz not found"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Restoring /dev/disk0, this will take a long time"
    dd if=userdata/disk/disk0_$serial_number.gz bs=64k | "${SSH_CMD[@]}" "gzip -d | dd of=/dev/disk0 bs=64k"
    echo_text "userdata/disk/disk0_$serial_number.gz restored to device"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'dump-disk0s1s1' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    mkdir -p userdata/disk
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ -s userdata/disk/disk0s1s1_$serial_number.gz ]; then
        echo_error "File exists, please rename or remove userdata/disk/disk0s1s1_$serial_number.gz first"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Dumping /dev/disk0s1s1, this will take several minutes"
    SYS_DEV=$(nr_detect_system_partition)
    [ -z "$SYS_DEV" ] && { echo_error "Cannot find system partition device"; exit 1; }
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt1 > /dev/null 2>&1 || true"
    "${SSH_CMD[@]}" "dd if=$SYS_DEV bs=64k | gzip -1 -" | dd of=userdata/disk/disk0s1s1_$serial_number.gz bs=64k
    echo_text "/dev/disk0s1s1 dumped as userdata/disk/disk0s1s1_$serial_number.gz"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'restore-disk0s1s1' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ ! -s userdata/disk/disk0s1s1_$serial_number.gz ]; then
        echo_error "userdata/disk/disk0s1s1_$serial_number.gz not found"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Restoring /dev/disk0s1s1, this will take several minutes"
    SYS_DEV=$(nr_detect_system_partition)
    [ -z "$SYS_DEV" ] && { echo_error "Cannot find system partition device"; exit 1; }
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt1 > /dev/null 2>&1 || true"
    dd if=userdata/disk/disk0s1s1_$serial_number.gz bs=64k | "${SSH_CMD[@]}" "gzip -d | dd of=$SYS_DEV bs=64k"
    echo_text "userdata/disk/disk0s1s1_$serial_number.gz restored to device"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'dump-disk0s1s2' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    mkdir -p userdata/disk
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ -s userdata/disk/disk0s1s2_$serial_number.gz ]; then
        echo_error "File exists, please rename or remove userdata/disk/disk0s1s2_$serial_number.gz first"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Dumping /dev/disk0s1s2, this will take a long time"
    DATA_DEV=$(nr_detect_data_partition)
    [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
    echo_text "Data partition: $DATA_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt2 > /dev/null 2>&1 || true"
    "${SSH_CMD[@]}" "dd if=$DATA_DEV bs=64k | gzip -1 -" | dd of=userdata/disk/disk0s1s2_$serial_number.gz bs=64k
    echo_text "/dev/disk0s1s2 dumped as userdata/disk/disk0s1s2_$serial_number.gz"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'restore-disk0s1s2' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ ! -s userdata/disk/disk0s1s2_$serial_number.gz ]; then
        echo_error "userdata/disk/disk0s1s2_$serial_number.gz not found"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    DATA_DEV=$(nr_detect_data_partition)
    [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
    echo_text "Data partition: $DATA_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt2 > /dev/null 2>&1 || true"
    dd if=userdata/disk/disk0s1s2_$serial_number.gz bs=64k | "${SSH_CMD[@]}" "gzip -d | dd of=$DATA_DEV bs=64k"
    echo_text "userdata/disk/disk0s1s2_$serial_number.gz restored to device"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'brute-force' ]; then
    echo_warn "Only compatible with iOS 7-8!"
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
    sleep 10
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    SYS_DEV=$(nr_detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/mount_hfs $SYS_DEV /mnt1 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    "${SSH_CMD[@]}" "/sbin/mount_hfs /dev/disk0s1s2 /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    "${SCP_CMD[@]}" root@127.0.0.1:/mnt1/System/Library/CoreServices/SystemVersion.plist . || true
    device_build_version=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_major=$(echo "$device_version" | cut -d. -f1)
    echo_text "Device Version: "$device_version" ("$device_build_version")"
    rm -f SystemVersion.plist
    if [ "$device_major" -eq 7 ] || [ "$device_major" -eq 8 ]; then
        :
    else
        echo_error "Incompatible version, unlimited passcode attempts is not supported"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    "${SSH_CMD[@]}" "cp -vf /com.apple.springboard.plist /mnt1"
    "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Library/Preferences/com.apple.springboard.plist /mnt2/mobile/Library/Preferences/com.apple.springboard.plist.bak"
    "${SSH_CMD[@]}" "ln -vs /com.apple.springboard.plist /mnt2/mobile/Library/Preferences/com.apple.springboard.plist"
    "${SSH_CMD[@]}" "rm -rf /mnt2/mobile/Library/SpringBoard/LockoutStateJournal.plist"
    echo_text "Now the device should get unlimited passcode attempts"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'install-trollstore-old' ]; then
    trollstore_app="${2:-Tips}"
    trollstore_app="${trollstore_app%.app}"
    echo_warn "Only compatible with iOS 14.0-16.6.1, 16.7 (20H18), 17.0"
    echo_warn "Target app: ${trollstore_app}.app"
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
    sleep 10
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    "${SSH_CMD[@]}" "/usr/bin/trollstoreinstaller ${trollstore_app}"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'exit-recovery' ]; then
    check=$("$bin"/irecovery -q | grep CPID | sed 's/CPID: //')
    replace=$("$bin"/irecovery -q | grep MODEL | sed 's/MODEL: //')
    deviceid=$("$bin"/irecovery -q | grep PRODUCT | sed 's/PRODUCT: //')
    ecid=$(printf "%d" "$("$bin"/irecovery -q | grep ECID | sed 's/ECID: //')")
    echo_text "CPID: "$check"   MODEL: "$replace"   PRODUCT: "$deviceid"   ECID: "$ecid""
    "$bin"/irecovery -n
    exit
elif [ "$1" = 'reset' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    "${SSH_CMD[@]}" "/usr/sbin/nvram oblit-inprogress=5"
    echo_text "Device should show a progress bar and erase all data after rebooting"
    echo_text "If running this command by mistake, click [Clear NVRAM] or SSH into device, run /usr/sbin/nvram -c"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'erase-setup' ]; then
    echo_warn "This feature is only for hello screen devices, on iOS 10+ the device will be erased, and on iOS 11.3+ system snapshot will be renamed to orig-fs, proceed at your own risk"
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
    sleep 10
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    ramdisk_major_version=${ramdisk_version%%.*}

    # 优先看 /mnt1 是否已挂载（mount_filesystems 可能已经挂好）
    if "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        system_partition=$(nr_detect_system_partition)
    else
        system_partition=$(nr_detect_system_partition)
        if [ -z "$system_partition" ]; then
            echo_error "Cannot find system partition device"
            killall iproxy > /dev/null 2>&1 || true
            if [ "$(uname)" = 'Linux' ]; then
                sudo killall usbmuxd > /dev/null 2>&1 || true
            fi
            exit 1
        fi
    fi
    echo_text "System partition: $system_partition"
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        "${SSH_CMD[@]}" "/sbin/mount_apfs "$system_partition" /mnt1 || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        "${SSH_CMD[@]}" "/sbin/mount_hfs "$system_partition" /mnt1 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    fi
    "${SCP_CMD[@]}" root@127.0.0.1:/mnt1/System/Library/CoreServices/SystemVersion.plist . || true
    if [ ! -s SystemVersion.plist ]; then
        echo_error "Unable to mount system partition, cannot continue"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    device_build_version=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_major_version=$(echo "$device_version" | cut -d. -f1)
    device_minor_version=$(echo "$device_version" | cut -d. -f2)
    device_patch_version=$(echo "$device_version" | cut -d. -f3); device_patch_version=${device_patch_version:-0}
    echo_text "Device Version: "$device_version" ("$device_build_version")"
    rm -f SystemVersion.plist
    if [ "$device_major_version" -gt 13 ] || ([ "$device_major_version" -eq 13 ] && [ "$device_minor_version" -ge 3 ]) || ([ "$device_major_version" -eq 12 ] && [ "$device_minor_version" -ge 5 ]) || ([ "$device_major_version" -eq 12 ] && [ "$device_minor_version" -eq 4 ] && [ "$device_patch_version" -ge 5 ]); then
        echo_error "Removing Setup.app is not supported on "$device_version" (up to 13.2.3 or 12.4.4)"; return
    else
        echo_text "rm -rf /mnt1/Applications/Setup.app"
        "${SSH_CMD[@]}" "rm -rf /mnt1/Applications/Setup.app"
        if [ "$device_major_version" -ge 10 ]; then
            echo_text "/usr/sbin/nvram oblit-inprogress=5"
            "${SSH_CMD[@]}" "/usr/sbin/nvram oblit-inprogress=5"
        fi
        if [ "$device_major_version" -eq 11 ] && [ "$device_minor_version" -ge 3 ] || [ "$device_major_version" -gt 11 ]; then
            system_snapshot=$("${SSH_CMD[@]}" "/usr/bin/snaputil -l /mnt1")
            if [ "$system_snapshot" != 'orig-fs' ]; then
                echo_text "/usr/bin/snaputil -n "$system_snapshot" orig-fs /mnt1"
                "${SSH_CMD[@]}" '/usr/bin/snaputil -n "$(/usr/bin/snaputil -l /mnt1)" orig-fs /mnt1'
            fi
        fi
    fi
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'disable-otareset' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt2/db/com.apple.xpc.launchd/disabled.plist"; then
        "${SSH_CMD[@]}" "/usr/bin/plutil -create /mnt2/db/com.apple.xpc.launchd/disabled.plist; sleep 1"
    fi
    "${SSH_CMD[@]}" "/usr/bin/plutil -key com.apple.mobile.softwareupdated -true /mnt2/db/com.apple.xpc.launchd/disabled.plist; /usr/bin/plutil -key com.apple.OTATaskingAgent -true /mnt2/db/com.apple.xpc.launchd/disabled.plist; /usr/bin/plutil -key com.apple.softwareupdateservicesd -true /mnt2/db/com.apple.xpc.launchd/disabled.plist; /usr/bin/plutil -key com.apple.mobile.obliteration -true /mnt2/db/com.apple.xpc.launchd/disabled.plist"
    "${SCP_CMD[@]}" resources/com.apple.MobileAsset.plist root@127.0.0.1:/mnt2/mobile/Library/Preferences
    "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/Preferences/com.apple.MobileAsset.plist"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" == 'disable-ota' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt2/db/com.apple.xpc.launchd/disabled.plist"; then
        "${SSH_CMD[@]}" "/usr/bin/plutil -create /mnt2/db/com.apple.xpc.launchd/disabled.plist; sleep 1"
    fi
    "${SSH_CMD[@]}" "/usr/bin/plutil -key com.apple.mobile.softwareupdated -true /mnt2/db/com.apple.xpc.launchd/disabled.plist; /usr/bin/plutil -key com.apple.OTATaskingAgent -true /mnt2/db/com.apple.xpc.launchd/disabled.plist; /usr/bin/plutil -key com.apple.softwareupdateservicesd -true /mnt2/db/com.apple.xpc.launchd/disabled.plist"
    "${SCP_CMD[@]}" resources/com.apple.MobileAsset.plist root@127.0.0.1:/mnt2/mobile/Library/Preferences
    "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/Preferences/com.apple.MobileAsset.plist"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'disable-reset' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt2/db/com.apple.xpc.launchd/disabled.plist"; then
        "${SSH_CMD[@]}" "/usr/bin/plutil -create /mnt2/db/com.apple.xpc.launchd/disabled.plist; sleep 1"
    fi
    "${SSH_CMD[@]}" "/usr/bin/plutil -key com.apple.mobile.obliteration -true /mnt2/db/com.apple.xpc.launchd/disabled.plist"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" == 'disable-thermalmonitord' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt2/db/com.apple.xpc.launchd/disabled.plist"; then
        "${SSH_CMD[@]}" "/usr/bin/plutil -create /mnt2/db/com.apple.xpc.launchd/disabled.plist; sleep 1"
    fi
    "${SSH_CMD[@]}" "/usr/bin/plutil -key com.apple.thermalmonitord -true /mnt2/db/com.apple.xpc.launchd/disabled.plist"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" == 'remove-icloud' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    echo_text "rm -rf /mnt2/mobile/Library/Accounts"
    "${SSH_CMD[@]}" "rm -rf /mnt2/mobile/Library/Accounts"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'skip-setup' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    "${SCP_CMD[@]}" resources/com.apple.purplebuddy.plist root@127.0.0.1:/mnt2/mobile/Library/Preferences
    "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Library/Preferences/com.apple.purplebuddy.plist"
    "${SSH_CMD[@]}" "ls -l /mnt2/mobile/Library/Preferences/com.apple.purplebuddy.plist"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'update-time' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    "${SSH_CMD[@]}" "date -s @$(date +%s)"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'clear-nvram' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    echo_text "/usr/sbin/nvram -c"
    "${SSH_CMD[@]}" "/usr/sbin/nvram -c"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'get-version' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    ramdisk_major_version=${ramdisk_version%%.*}

    # 优先看 /mnt1 是否已挂载（mount_filesystems 可能已经挂好）
    if "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        system_partition=$(nr_detect_system_partition)
    else
        system_partition=$(nr_detect_system_partition)
        if [ -z "$system_partition" ]; then
            echo_error "Cannot find system partition device"
            killall iproxy > /dev/null 2>&1 || true
            if [ "$(uname)" = 'Linux' ]; then
                sudo killall usbmuxd > /dev/null 2>&1 || true
            fi
            exit 1
        fi
    fi
    echo_text "System partition: $system_partition"
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        "${SSH_CMD[@]}" "/sbin/mount_apfs "$system_partition" /mnt1 || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        "${SSH_CMD[@]}" "/sbin/mount_hfs "$system_partition" /mnt1 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    fi
    "${SCP_CMD[@]}" root@127.0.0.1:/mnt1/System/Library/CoreServices/SystemVersion.plist . || true
    if [ ! -s SystemVersion.plist ]; then
        echo_error "Unable to mount system partition, try using a higher ramdisk version"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    device_build_version=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    echo_text "Device Version: "$device_version" ("$device_build_version")"
    rm -f SystemVersion.plist
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'reset-78' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    SYS_DEV=$(nr_detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/mount_hfs $SYS_DEV /mnt1 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    "${SSH_CMD[@]}" "/sbin/mount_hfs /dev/disk0s1s2 /mnt2 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    "${SCP_CMD[@]}" root@127.0.0.1:/mnt1/System/Library/CoreServices/SystemVersion.plist . || true
    device_build_version=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_major_version=$(echo "$device_version" | cut -d. -f1)
    echo_text "Device Version: "$device_version" ("$device_build_version")"
    rm -f SystemVersion.plist
    if [ "$device_major_version" -ne 7 ] && [ "$device_major_version" -ne 8 ]; then
        echo_error "Incompatible version, you may select Erase All (iOS 9+) option"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            sudo killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    "${SSH_CMD[@]}" "cp -vf /com.apple.springboard.plist /mnt1"
    "${SSH_CMD[@]}" "/usr/bin/plutil -key SBDeviceWipeEnabled -true /mnt1/com.apple.springboard.plist"
    "${SSH_CMD[@]}" "/usr/bin/plutil -key SBDeviceLockFailedAttempts -type int -value 10 /mnt1/com.apple.springboard.plist"
    "${SSH_CMD[@]}" "mv -vf /mnt2/mobile/Library/Preferences/com.apple.springboard.plist /mnt2/mobile/Library/Preferences/com.apple.springboard.plist.bak"
    "${SSH_CMD[@]}" "ln -vs /com.apple.springboard.plist /mnt2/mobile/Library/Preferences/com.apple.springboard.plist"
    "${SSH_CMD[@]}" "rm -rf /mnt2/mobile/Library/SpringBoard/LockoutStateJournal.plist"
    echo_text "Reboot to lock screen, enter a wrong passcode to erase device"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'install-trollstore' ]; then
    trollstore_app="${2:-Tips}"
    trollstore_app="${trollstore_app%.app}"
    echo_warn "Only compatible with iOS 14.0-16.6.1, 16.7 (20H18), 17.0"
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
    sleep 10
    echo_text "Checking TrollStore.tar..."
    if [[ -z "$(ls resources/sshtars | grep TrollStore.tar)" ]]; then
        echo_text "Didn't find TrollStore.tar, downloading..."
        curl -LO --progress-bar "$proxy/noncodeguy/Ramdisque/main/resources/sshtars/TrollStore.tar"
        mv TrollStore.tar resources/sshtars/TrollStore.tar
    fi
    echo_text "Target app: ${trollstore_app}.app"
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    if ! "${SSH_CMD[@]}" "test -e \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\""; then
        echo_error "${trollstore_app}.app is not installed on device, cannot continue, exit"
        exit
    fi
    "${SSH_CMD[@]}" "mv -vn \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\"/${trollstore_app} \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\"/${trollstore_app}_TROLLSTORE_BACKUP"
    "${SSH_CMD[@]}" "cp -v /usr/trollstore/PersistenceHelper \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\"/${trollstore_app}"
    "${SSH_CMD[@]}" "cp -v /usr/trollstore/trollstorehelper \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\""
    "${SSH_CMD[@]}" "chmod 755 \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\"/${trollstore_app} \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\"/trollstorehelper"
    "${SSH_CMD[@]}" "/usr/sbin/chown _installd:_installd \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\"/${trollstore_app}"
    "${SSH_CMD[@]}" "/usr/sbin/chown root:wheel \"\$(find /mnt2/containers/Bundle/Application -type d -name ${trollstore_app}.app)\"/trollstorehelper"
    "${SCP_CMD[@]}" resources/sshtars/TrollStore.tar root@127.0.0.1:/mnt2/tmp
    "${SSH_CMD[@]}" "mv /mnt2/tmp/TrollStore.tar /mnt2/mobile/Media"
    "${SSH_CMD[@]}" "/usr/sbin/chown mobile:mobile /mnt2/mobile/Media/TrollStore.tar"
    echo_text "TrollStore helper installed to ${trollstore_app}.app"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'dump-baseband' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    bb="Mav5"
    root="/mnt1/"
    root2="/"
    temp="/mnt2/tmp"
    echo_text "Getting device version..."
    device_vers=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    case $deviceid in
        iPhone4,1 ) bb="Trek";;
        iPhone5,[34] ) bb="Mav7Mav8";;
    esac
    echo_text "Creating baseband.tar"
    case $device_vers in
        5* ) "${SCP_CMD[@]}" root@127.0.0.1:${root}usr/standalone/firmware/$bb-personalized.zip .;;
        6* ) "${SCP_CMD[@]}" root@127.0.0.1:${root}usr/local/standalone/firmware/Baseband/$bb/$bb-personalized.zip .;;
    esac
    case $device_vers in
        [56]* )
            mkdir -p usr/local/standalone/firmware/Baseband/$bb
            file_extract $bb-personalized.zip usr/local/standalone/firmware/Baseband/$bb
            cp $bb-personalized.zip usr/local/standalone/firmware/Baseband/$bb
        ;;
        * )
            "${SSH_CMD[@]}" "cd $root; tar -cvf $temp/baseband.tar ${root2}usr/local/standalone/firmware"
            "${SCP_CMD[@]}" root@127.0.0.1:$temp/baseband.tar .
            if [[ ! -s baseband.tar ]]; then
                error "Dumping baseband tar failed. Please run the script again" \
                      "* If your device is on iOS 9 or newer, make sure to set the version of the SSH ramdisk correctly."
            fi
            tar -xvf baseband.tar -C .
            rm baseband.tar
            pushd usr/local/standalone/firmware/Baseband/$bb >/dev/null
            zip -r0 $bb-personalized.zip *
            file_extract $bb-personalized.zip
            popd >/dev/null
        ;;
    esac
    if [[ $deviceid == "iPhone4,1" ]]; then
        mkdir -p usr/standalone/firmware
        cp usr/local/standalone/firmware/Baseband/$bb/$bb-personalized.zip usr/standalone/firmware
    fi
    tar -cvf baseband-$device_ecid.tar usr
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'install-bootstrap789' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    jelbrek="$SCRIPT_DIR/resources/sshtars/jailtars"
    echo_text "Please read the message below:"
    warn "This will install the jailbreak bootstrap with Cydia/Melder installed to your device."
    warn "Do NOT continue if your device is not a 64-bit device on iOS 7/8/9! Also do this at your own risk."
    warn "You might also need your device to be freshly restored/erased and never booted for this to work."
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit..."
    sleep 10
    "${SSH_CMD[@]}" "/sbin/mount_hfs /dev/disk0s1s1 /mnt1; /sbin/mount_hfs /dev/disk0s1s2 /mnt2"
    device_vers=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    vers_major==${device_vers%%.*}
    case $device_vers in
        [789].* ) :;;
        * )
            echo_text "iOS version does not seem to be in the supported range. Cannot continue."
            "${SSH_CMD[@]}" "reboot"
            exit 0
        ;;
    esac
    cp resources/sshtars/jailtars/freeze.tar.gz .
    gzip -d freeze.tar.gz
    cat freeze.tar | "${SSH_CMD[@]}" "cd /mnt1; tar -xvf - -C .; mv private/var/lib private"
    if [[ $vers_major == 9 ]]; then
        cat $jelbrek/launchctl.tar | "${SSH_CMD[@]}" "tar -xvf - -C /mnt1"
    fi
    cat $jelbrek/melder.tar | "${SSH_CMD[@]}" "tar -xf - -C /mnt1"
    cp $jelbrek/openssh.tar.gz $jelbrek/openssl.tar.gz .
    gzip -d openssh.tar.gz
    gzip -d openssl.tar.gz
    cat openssh.tar | "${SSH_CMD[@]}" "tar -xf - -C /mnt1"
    cat openssl.tar | "${SSH_CMD[@]}" "tar -xf - -C /mnt1"
    case $device_vers in
        9.3.[45] ) :;;
        9.[23]*  ) "${SCP_CMD[@]}" -P 2222 $jelbrek/io.pangu93.loader.plist root@127.0.0.1:/mnt1/Library/LaunchDaemons;;
        7.* | 8.[012]* ) # remove patcyh
            "${SSH_CMD[@]}"  "cd /mnt1; rm Library/MobileSubstrate/DynamicLibraries/patcyh* private/lib/dpkg/info/com.saurik.patcyh* usr/lib/libpatcyh.dylib"
            cat nopatcyh.tar | "${SSH_CMD[@]}" "cd /mnt1; tar -xvf - -C .; mv private/var/lib/dpkg/* private/lib/dpkg"
            tar -xf $jelbrek/nopatcyh.tar
            mv private/var/lib/dpkg/status .
            cat $jelbrek/melder.status >> status
            "${SCP_CMD[@]}" status root@127.0.0.1:/mnt1/private/lib/dpkg/status
        ;;
    esac
    "${SSH_CMD[@]}" "cd /mnt1; mv private/var/mobile/Library/Preferences/com.apple.springboard.plist private; rm -r private/var/*; touch .cydia_no_stash"
    "${SSH_CMD[@]}" "cd /mnt2; ln -s /private/lib; cd mobile/Library/Preferences; rm -f com.apple.springboard.plist; ln -s /private/com.apple.springboard.plist; /usr/sbin/chown 501:501 com.apple.springboard.plist"
    echo_text "Installing bootstrap done."
    echo_text "If your device is iOS 7 on A7 (iPhone 5s/iPad mini 2/3 or iPad Air 1), stay connected, proceed to install Untether."
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'install-untether7' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    echo_text "Please read the message below:"
    warn "This will install the iOS 7 untether for your device and iOS version. Make sure that bootstrap is already installed."
    warn "Do NOT continue if your device is not on iOS 7! Also do this at your own risk."
    device_vers=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    "${SSH_CMD[@]}" "/sbin/mount_hfs /dev/disk0s1s1 /mnt1"
    if [[ $device_vers != "7."* ]]; then
        echo_text "iOS version does not seem to be in the supported range. Cannot continue."
        "${SSH_CMD[@]}" "reboot"
        exit 0
    fi
    case $device_vers in
        "7.1"* ) untether="panguaxe.tar";;
        "7.0"  ) untether="evasi0n7-untether-70.tar";;
        "7.0"* ) untether="evasi0n7-untether.tar";;
    esac
    cat $jelbrek/$untether | "${SSH_CMD[@]}" -p 2222 root@127.0.0.1 "tar -xf - -C /mnt1"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'install-openssh' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        sudo systemctl stop usbmuxd > /dev/null 2>&1 || true
        sudo killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        sudo usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    echo_text "Please read the message below:"
    warn "This will install files for OpenSSH to your device. Make sure that your device is jailbroken, and filesystems are already mounted."
    warn "Do NOT continue if your device is not jailbroken. Also do this at your own risk."
    # A6 devices and below if/else codeblock
    "${SSH_CMD[@]}" "mount_filesystems pv"
    cp $jelbrek/openssh.tar.gz $jelbrek/openssl.tar.gz .
    gzip -d openssh.tar.gz
    gzip -d openssl.tar.gz
    cat openssh.tar | "${SSH_CMD[@]}" "tar -xf - -C /mnt1"
    cat openssl.tar | "${SSH_CMD[@]}" "tar -xf - -C /mnt1"
    if (( device_proc <= 6 )); then
        cat $jelbrek/sshdeb.tar | "${SSH_CMD[@]}" "tar -xf - -C /mnt1"
    fi
    echo_text "Done."
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        sudo killall usbmuxd > /dev/null 2>&1 || true
    fi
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
            BOOT_DIR="sshramdisk/$2"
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
            exit
        fi
    

        major=$(cat "$BOOT_DIR/version.txt" | awk -F. '{print $1}')
        minor=$(cat "$BOOT_DIR/version.txt" | awk -F. '{print $2}')
        major=${major:-0}
        minor=${minor:-0}
        echo_text "Ramdisk Version: "$(cat "$BOOT_DIR/version.txt")""
    fi
    if [[ "$iboot_only" == '1' ]]; then
        BOOT_DIR="$SCRIPT_DIR/sshramdisk"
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
    if [ "$check" = '0x8010' ] || [ "$check" = '0x8015' ] || [ "$check" = '0x8011' ] || [ "$check" = '0x8012' ]; then
        "$bin"/irecovery -c go
    fi
    sleep 5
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
        echo_text "Sending kernelcache"
        "$bin"/irecovery -f "$BOOT_DIR/kernelcache.img4"
        echo_text "Booting..."
        "$bin"/irecovery -c bootx

        echo_text "Device should now show code waterfall on screen."
        exit
    fi
fi

# ===== 设备信息获取：正常模式 → DFU/Recovery → 报错 =====
if get_info_from_normal; then
    echo_text "Detected via ideviceinfo: ${deviceid} (BoardID: ${replace}, CPID: ${check})"
elif get_info_from_irecovery; then
    echo_text "Detected via irecovery: ${deviceid} (BoardID: ${replace}, CPID: ${check})"
else
    echo_error "Cannot detect device."
    echo_error "Connect the device in normal mode (trusted) or DFU/Recovery, then retry."
    echo_error "Usage: ./sshrd64 <version>"
    exit 1
fi

# 如果 version 还没定（正常模式能拿到），从 ideviceinfo 补
if [ -z "$version" ]; then
    version=$("$bin"/ideviceinfo -s -k ProductVersion 2>/dev/null) || {
        echo_error "Cannot detect iOS version. Pass it explicitly: ./sshrd64 <version>"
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
    echo_error "Usage: ./sshrd64 <version>   e.g. ./sshrd64 18.7.12"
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


# ===== 关键改动 1：清工作区，但保留已保存的 ramdisk 子目录 =====
rm -rf work 12rd; mkdir -p work sshramdisk
find sshramdisk -maxdepth 1 -type f -delete 2>/dev/null || true

"$bin"/img4tool -e -s resources/shsh/"${check}".shsh -m work/IM4M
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

"$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/iBSS[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]dfu[/]//')" -o work/iBSS.dec -k "$ibss_ivkey"
"$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/iBEC[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]dfu[/]//')" -o work/iBEC.dec -k "$ibec_ivkey"

if [ ! -s work/iBSS.dec ] || [ ! -s work/iBEC.dec ]; then
    echo_error "Failed to decrypt iBSS/iBEC (img4 -k produced no output)"
    echo_error "ibss_ivkey length: ${#ibss_ivkey}, ibec_ivkey length: ${#ibec_ivkey}"
    exit 1
fi

if ([ "$major" -eq 10 ] && [ "$minor" -lt 3 ] || [ "$major" -lt 10 ]) || ([ "$major" -le 12 ] && ([ "$deviceid" = 'iPad6,3' ] || [ "$deviceid" = 'iPad6,4' ] || [ "$deviceid" = 'iPad6,7' ] || [ "$deviceid" = 'iPad6,8' ] || [ "$deviceid" = 'iPad6,11' ] || [ "$deviceid" = 'iPad6,12' ])); then
    "$bin"/kairos work/iBSS.dec work/iBSS.patched
    "$img4" -i work/iBSS.patched -o sshramdisk/iBSS.img4 -M work/IM4M -A -T ibss
    "$bin"/kairos work/iBEC.dec work/iBEC.patched -b "rd=md0 debug=0x2014e -v wdt=-1 `if [ "$check" = '0x8960' ] || [ "$check" = '0x7000' ] || [ "$check" = '0x7001' ]; then echo "nand-enable-reformat=1 -restore"; fi` `if [ "$major" -lt 10 ]; then echo "amfi=0xff cs_enforcement_disable=1"; fi`" -n
    "$img4" -i work/iBEC.patched -o sshramdisk/iBEC.img4 -M work/IM4M -A -T ibec
elif ([ "$deviceid" = 'iPad6,3' ] || [ "$deviceid" = 'iPad6,4' ] || [ "$deviceid" = 'iPad6,7' ] || [ "$deviceid" = 'iPad6,8' ] || [ "$deviceid" = 'iPad6,11' ] || [ "$deviceid" = 'iPad6,12' ]) && [ "$major" -eq 16 ]; then
    cp -v resources/16.4/"$replace"_16.4_iBSS.img4 sshramdisk/iBSS.img4
    cp -v resources/16.4/"$replace"_16.4_iBEC.img4 sshramdisk/iBEC.img4
else
    "$bin"/iBoot64Patcher work/iBSS.dec work/iBSS.patched
    "$img4" -i work/iBSS.patched -o sshramdisk/iBSS.img4 -M work/IM4M -A -T ibss
    "$bin"/iBoot64Patcher work/iBEC.dec work/iBEC.patched -b "rd=md0 debug=0x2014e -v wdt=-1 `if [ "$check" = '0x8960' ] || [ "$check" = '0x7000' ] || [ "$check" = '0x7001' ]; then echo "nand-enable-reformat=1 -restore"; fi`" -n
    "$img4" -i work/iBEC.patched -o sshramdisk/iBEC.img4 -M work/IM4M -A -T ibec
fi

if [[ "$iboot_only" == '0' ]]; then
    if [ "$major" -lt 10 ]; then
        if [ -z "$kernelcache_ivkey" ]; then
            echo_error "Kernelcache ivkey missing in resources/ivkey (needed for iOS < 10)"
            echo_error "Add: ${replace}_${version}_Kernelcache=\"<IV+KEY>\""
            exit 1
        fi
        "$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/kernelcache.release/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" -o work/kernelcache.im4p -k "$kernelcache_ivkey" -D
        "$img4" -i work/kernelcache.im4p -o sshramdisk/kernelcache.img4 -M work/IM4M -T rkrn
    else
        "$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/kernelcache.release/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" -o work/kcache.raw
        "$bin"/KPlooshFinder work/kcache.raw work/kcache.patched
        "$bin"/kerneldiff work/kcache.raw work/kcache.patched work/kc.bpatch
        "$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/kernelcache.release/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1)" -o sshramdisk/kernelcache.img4 -M work/IM4M -T rkrn -P work/kc.bpatch `if [ "$(uname)" = 'Linux' ]; then echo "-J"; fi`
    fi

    if [ "$major" -eq 10 ] && [ "$minor" -lt 3 ]; then
        "$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/DeviceTree[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' | cut -d\> -f2 | cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]all_flash[.].*[.]production[/]//')" -o sshramdisk/devicetree.img4 -M work/IM4M -T rdtr
    elif [ "$major" -lt 10 ]; then
        if [ -z "$devicetree_ivkey" ]; then
            echo_error "DeviceTree ivkey missing in resources/ivkey (needed for iOS < 10)"
            echo_error "Add: ${replace}_${version}_DeviceTree=\"<IV+KEY>\""
            exit 1
        fi
        "$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/DeviceTree[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' | cut -d\> -f2 | cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]all_flash[.].*[.]production[/]//')" -o work/dtree.raw -k "$devicetree_ivkey"
        "$img4" -i work/dtree.raw -o sshramdisk/devicetree.img4 -A -M work/IM4M -T rdtr
    else
        "$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/DeviceTree[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]//')" -o sshramdisk/devicetree.img4 -M work/IM4M -T rdtr
    fi

    if [ "$major" -ge 16 ]; then
        "$img4" -i work/"$(awk "/""${replace}""/{x=1}x&&/sep-firmware[.]/{print;exit}" work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | sed 's/Firmware[/]all_flash[/]//')" -o sshramdisk/sep-firmware.img4 -M work/IM4M -T rsep
    fi

    if [ "$(uname)" = 'Darwin' ]; then
        if [ "$major" -ge 12 ]; then
            "$img4" -i work/"$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)".trustcache -o sshramdisk/trustcache.img4 -M work/IM4M -T rtsc
        fi
        if [ "$major" -lt 10 ]; then
            if [ -z "$restoreramdisk_ivkey" ]; then
                echo_error "RestoreRamDisk ivkey missing in resources/ivkey (needed for iOS < 10)"
                exit 1
            fi
            "$img4" -i work/"$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)" -o work/ramdisk.dmg -k "$restoreramdisk_ivkey"
        else
            "$img4" -i work/"$(/usr/bin/plutil -extract "BuildIdentities".0."Manifest"."RestoreRamDisk"."Info"."Path" xml1 -o - work/BuildManifest.plist | grep '<string>' |cut -d\> -f2 |cut -d\< -f1 | head -1)" -o work/ramdisk.dmg
        fi
    else
        if [ "$major" -ge 12 ]; then
            "$img4" -i work/"$("$bin"/PlistBuddy work/BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')".trustcache -o sshramdisk/trustcache.img4 -M work/IM4M -T rtsc
        fi
        if [ "$major" -lt 10 ]; then
            if [ -z "$restoreramdisk_ivkey" ]; then
                echo_error "RestoreRamDisk ivkey missing in resources/ivkey (needed for iOS < 10)"
                exit 1
            fi
            "$img4" -i work/"$("$bin"/PlistBuddy work/BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')" -o work/ramdisk.dmg -k "$restoreramdisk_ivkey"
        else
            "$img4" -i work/"$("$bin"/PlistBuddy work/BuildManifest.plist -c "Print BuildIdentities:0:Manifest:RestoreRamDisk:Info:Path" | sed 's/"//g')" -o work/ramdisk.dmg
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
            "$img4" -i "$rdpath" -o ramdisk12.dmg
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

    # --- 主注入：智能 grow 循环 ---
    # 每次从原始 work/ramdisk.dmg 复制，失败 +10MB 重试，避免硬编码过大/过小
    echo_text "Injecting $(basename "$sshtar_src") into ramdisk (tool: $(basename "$rd_tool"))"
    go=1
    while [ "$go" -ne 0 ]; do
        cp -v work/ramdisk.dmg work/temprd
        echo_text "Growing to ${rd_grow} bytes"
        "$rd_tool" work/temprd grow "$rd_grow"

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
    "$img4" -i work/ramdisk.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -A -T rdsk
    if [ "$(uname)" = 'Darwin' ]; then
        if [ "$major" -eq 16 ] && [ "$minor" -ge 1 ] || [ "$major" -gt 16 ]; then
            "$img4" -i work/ramdisk1.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -A -T rdsk
        else
            "$img4" -i work/ramdisk.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -A -T rdsk
        fi
    else
        "$img4" -i work/ramdisk.dmg -o sshramdisk/ramdisk.img4 -M work/IM4M -A -T rdsk
    fi
    rm -rf work 12rd

    # ===== 关键改动 2：统一把 sshramdisk/ 根目录下所有文件移到 <ECID>-<Device>-<Version>/ =====
    mkdir -p "$SAVE_DIR"
    for f in sshramdisk/*; do
        [ -f "$f" ] && mv "$f" "$SAVE_DIR/"
    done

    echo_text "Finished! Ramdisk saved to: $SAVE_DIR"
else
    echo_text "Successfully saved iBoot components."
fi