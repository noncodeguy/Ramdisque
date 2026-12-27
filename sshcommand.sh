set -euo pipefail
cd "$(dirname "$0")"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR" || exit 1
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

file_size() {
    if stat -c%s "$1" >/dev/null 2>&1; then
        stat -c%s "$1"
    else
        stat -f%z "$1"
    fi
}

use_proxy=0
_remaining=()
for _arg in "$@"; do
    case "$_arg" in
        --proxy) use_proxy=1 ;;
        *) _remaining+=("$_arg") ;;
    esac
done
if [ ${#_remaining[@]} -gt 0 ]; then
    set -- "${_remaining[@]}"
else
    set --
fi
if [[ "$use_proxy" == '1' ]]; then
    proxy="https://gh-proxy.org/raw.githubusercontent.com"
else
    proxy="https://raw.githubusercontent.com"
fi

if [[ "$(uname -s)" == "Darwin" ]]; then
    bin="$bindir/Darwin"
elif [[ "$(uname -s)" == "Linux" ]]; then
    if [[ "$(uname -m)" == "x86_64" ]]; then
        bin="$bindir/Linux/x86_64"
    elif [[ "$(uname -m)" == "arm64" ]]; then
        bin="$bindir/Linux/arm64"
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
        "$bin/Linux/x86_64/lib" \
        "$bin/Linux/arm64/lib"; do
        if [ -d "$_libdir" ]; then
            export LD_LIBRARY_PATH="$_libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
            break
        fi
    done
    unset _libdir
fi

version="${1:-}"
trollstore_app="${2:-Tips}"
trollstore_app="${trollstore_app%.app}"
bindir="$DIR/bin"
jelbrek="$DIR/resources/sshtars/jailbreak"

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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
}

detect_system_partition() {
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

detect_data_partition() {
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

detect_blob_device() {
    "${SSH_CMD[@]}" '
        for c in /dev/rdisk2 /dev/rdisk1 /dev/rdisk0; do
            [ -e "$c" ] && echo "$c" && break
        done
    ' | tr -d '\r'
}

device_send_rdtar() {
    echo_text "Sending and extracting $1"
    if [[ "${2:-}" == "gz" ]]; then
        gzip -dc "$1.gz" | "${SSH_CMD[@]}" "tar -xvf - -C /mnt1"
        return
    fi
    cat "$1" | "${SSH_CMD[@]}" "tar -xvf - -C /mnt1"
}

check_jelbrek() {
    JB_ROOT="$DIR/resources/sshtars"   
    JB_DIR="$JB_ROOT/jailbreak"    
    JB_TAR="$JB_ROOT/jelbrek.tar.xz"

    if [ ! -d "$JB_DIR" ]; then
        echo_text "Getting jailbreak resources..."
        curl -L --progress-bar -o "$JB_TAR" \
            "$proxy/noncodeguy/Ramdisque/main/resources/sshtars/jelbrek.tar.xz" \
            || { echo_error "download failed"; exit 1; }

        echo_text "Unzipping file..."
        tar Jxvf "$JB_TAR" -C "$JB_ROOT" \
            || { echo_error "extract failed"; exit 1; }

        rm -f "$JB_TAR"
        echo_text "Jailbreak resources downloaded"
    else
        echo_text "Found available jailbreak tars"
    fi
    jelbrek="$JD_DIR"
}

trap ERR_HANDLER EXIT

if [ "$version" = "-h" ] || [ "$version" = "--help" ] || [ "$version" = "help" ]; then
    echo_text "Basic usage:"
    echo_code "./sshcommand.sh <action> --proxy"
    exit 0
fi

if [ "$(uname)" = 'Darwin' ]; then
    /usr/bin/xattr -cr "$bin"
fi
chmod -R 777 "$(uname)" userdata > /dev/null 2>&1 || true

if [ "$1" = 'check' ]; then
    check_jelbrek
elif [ "$1" = 'jailbreak' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
                echo_text "* https://gh-proxy.org/github.com/LukeZGD/aquila-app"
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
            echo_text "* https://gh-proxy.org/github.com/LukeZGD/EverPwnage"
            sleep 5
        ;;
        10.* )
            echo_text "* For this version, use socket to jailbreak your device."
            echo_text "* https://gh-proxy.org/github.com/staturnzz/socket"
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
            echo_text "* Supported versions are: 3.1 to 9.3.4"
            exit 1
        ;;
    esac
    echo
    echo_text "* Before continuing, make sure that your device does not have a jailbreak yet."
    echo_text "* No data will be lost, but please back up your data just in case."
    sleep 2
    echo_text "Waiting 10s..."
    sleep 10

    jb="$JB_DIR/"
    jelbrek="$JB_DIR"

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
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'dump-blobs' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    version=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    version=${version%%.*}

    # 32 位设备（iOS 1-4）在 ramdisk 里无法 dump 有效 SHSH blob
    if [ "$version" -le 4 ]; then
        echo_warn "Onboard SHSH blob dumping inside SSH ramdisk is not supported on iOS $version (32-bit devices)"
        echo_warn "The SHSH blob is stored at a NAND page location that rdisk0 head 4MB does not cover."
        echo_warn "Please use Legacy iOS Kit's 'Save SHSH Blobs -> Onboard Blobs' instead:"
        echo_warn "  https://gh-proxy.org/github.com/LukeZGD/Legacy-iOS-Kit/wiki/Saving-onboard-SHSH-blobs-of-current-iOS-version"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    if [ "$version" -ge 16 ]; then
        echo_text "If your device is on 16.0+, it is recommended to use Legacy iOS Kit to dump fully useful blobs (in NORMAL mode via OpenSSH, not Ramdisk), go here for more details: https://gh-proxy.org/github.com/LukeZGD/Legacy-iOS-Kit/wiki/Saving-onboard-SHSH-blobs-of-current-iOS-version"
    fi
    BLOB_DEV=$(detect_blob_device)
    if [ -z "$BLOB_DEV" ]; then
        echo_error "No /dev/rdisk device found on device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "Blob source: $BLOB_DEV"
    "${SSH_CMD[@]}" "cat $BLOB_DEV" | dd of=dump.raw bs=256 count=$((0x4000))
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    echo_text "Blob raw dumped to dump.raw"
    exit
elif [ "$1" = 'reboot' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    "${SSH_CMD[@]}" "/sbin/reboot"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'backup-activation' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    else
        echo_text "Detected disk is HFS+ filesystem..."
        set -- backup-activation-hfs "$@" 
    fi
elif [ "$1" = 'backup-activation-hfs' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    SYS_DEV=$(detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 9 ] && [ "$device_minor" -eq 3 ]; then
        echo_warn "On 9.3.x activation_record.plist won't be recognized, you will need to hacktivate the device later, do not proceed if this is not what you expected"
        echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
        sleep 10
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 9 ] && [ "$device_minor" -lt 3 ] || [ "$device_major" -eq 8 ]; then
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 7 ]; then
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
elif [ "$1" = 'restore-activation' ]; then
    ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    ramdisk_major=${ramdisk_version%%.*}
    ramdisk_minor=$(echo "$ramdisk_version" | cut -d. -f2)
    if [[ "$ramdisk_major" -gt 10 ]] || [[ "$ramdisk_major" -eq 10 && "$ramdisk_minor" -ge 3 ]]; then
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
            sleep .1
            echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
                echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    else
        echo_text "Detected HFS+ filesystem (iOS $ramdisk_version)..."
        set -- restore-activation-hfs "$@" 
    fi
elif [ "$1" = 'restore-activation-hfs' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    SYS_DEV=$(detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
                echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
            fi
            exit
        fi
        "${SSH_CMD[@]}" "/usr/libexec/seputil --load /mnt1/usr/standalone/firmware/sep-firmware.img4 || true"
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 9 ] && [ "$device_minor" -eq 3 ]; then
        echo_warn "On 9.3.x activation_record.plist won't be recognized, to hacktivate device, add key a6vjPkzcRjrsXmniFsm0dg in CacheExtra item in com.apple.MobileGestalt.plist"
        sleep 3
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif ([ "$device_major" -eq 8 ] && [ "$device_minor" -ge 3 ]) || ([ "$device_major" -eq 9 ] && [ "$device_minor" -lt 3 ]); then
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    elif [ "$device_major" -eq 8 ] && [ "$device_minor" -lt 3 ] || [ "$device_major" -eq 7 ]; then
        echo_warn "Restoring activation_record.plist through SSH ramdisk is not supported on 64-bit iOS 7.0-8.2, which will cause bootloop, and DO NOT do this manually! Only com.apple.commcenter.device_specific_nobackup.plist and IC-Info.sisv will be restored"
        echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
        sleep 10
        DATA_DEV=$(detect_data_partition)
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
elif [ "$1" = 'dump-nand' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    mkdir -p userdata/disk
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    # 多级 fallback 获取设备标识
    device_tag=""
    device_tag=$("$bin"/ideviceinfo -k SerialNumber 2>/dev/null | tr -d '[:space:]' || true)
    if [ -z "$device_tag" ]; then
        device_tag=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r,/')
    fi
    if [ -z "$device_tag" ]; then
        device_tag="unknown"
        echo_warn "Cannot detect serial or model, using 'unknown' as filename tag"
    fi
    echo_text "Device tag: $device_tag"

    out_file="userdata/disk/disk0_${device_tag}.gz"
    if [ -s "$out_file" ]; then
        echo_error "File exists, please rename or remove $out_file first"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Dumping /dev/rdisk0 (this may take a long time)..."
    "${SSH_CMD[@]}" "cat /dev/rdisk0" | gzip -1 - > "$out_file"

    gz_size=$(file_size "$out_file" 2>/dev/null || stat -c%s "$out_file" 2>/dev/null || echo 0)
    if [ "$gz_size" -lt 1024 ]; then
        echo_error "Dump produced suspiciously small file ($gz_size bytes). /dev/rdisk0 may not be readable in this ramdisk."
        rm -f "$out_file"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "/dev/rdisk0 dumped as $out_file ($(du -h "$out_file" | cut -f1))"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'restore-nand' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    # 与 dump-nand 完全相同的 tag 逻辑，确保文件名一致
    device_tag=""
    device_tag=$("$bin"/ideviceinfo -k SerialNumber 2>/dev/null | tr -d '[:space:]' || true)
    if [ -z "$device_tag" ]; then
        device_tag=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r,/')
    fi
    if [ -z "$device_tag" ]; then
        device_tag="unknown"
    fi
    echo_text "Device tag: $device_tag"

    in_file="userdata/disk/disk0_${device_tag}.gz"
    if [ ! -s "$in_file" ]; then
        echo_error "$in_file not found"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Restoring /dev/rdisk0 (this may take a long time)..."
    gzip -dc "$in_file" | "${SSH_CMD[@]}" "cat > /dev/rdisk0"
    echo_text "$in_file restored to device"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'dump-disk0s1s1' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    mkdir -p userdata/disk
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    device_tag=""
    device_tag=$("$bin"/ideviceinfo -k SerialNumber 2>/dev/null | tr -d '[:space:]' || true)
    if [ -z "$device_tag" ]; then
        device_tag=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r,/')
    fi
    [ -z "$device_tag" ] && device_tag="unknown"
    echo_text "Device tag: $device_tag"

    out_file="userdata/disk/disk0s1s1_${device_tag}.gz"
    if [ -s "$out_file" ]; then
        echo_error "File exists, please rename or remove $out_file first"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Dumping /dev/disk0s1s1, this will take several minutes"
    SYS_DEV=$(detect_system_partition)
    [ -z "$SYS_DEV" ] && { echo_error "Cannot find system partition device"; exit 1; }
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt1 > /dev/null 2>&1 || true"
    "${SSH_CMD[@]}" "dd if=$SYS_DEV bs=64k | gzip -1 -" | dd of="$out_file" bs=64k
    echo_text "/dev/disk0s1s1 dumped as $out_file"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'restore-disk0s1s1' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    device_tag=""
    device_tag=$("$bin"/ideviceinfo -k SerialNumber 2>/dev/null | tr -d '[:space:]' || true)
    if [ -z "$device_tag" ]; then
        device_tag=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r,/')
    fi
    [ -z "$device_tag" ] && device_tag="unknown"
    echo_text "Device tag: $device_tag"

    in_file="userdata/disk/disk0s1s1_${device_tag}.gz"
    if [ ! -s "$in_file" ]; then
        echo_error "$in_file not found"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Restoring /dev/disk0s1s1, this will take several minutes"
    SYS_DEV=$(detect_system_partition)
    [ -z "$SYS_DEV" ] && { echo_error "Cannot find system partition device"; exit 1; }
    echo_text "System partition: $SYS_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt1 > /dev/null 2>&1 || true"
    dd if="$in_file" bs=64k | "${SSH_CMD[@]}" "gzip -d | dd of=$SYS_DEV bs=64k"
    echo_text "$in_file restored to device"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'dump-disk0s1s2' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    mkdir -p userdata/disk
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ -s userdata/disk/disk0s1s2_$serial_number.gz ]; then
        echo_error "File exists, please rename or remove userdata/disk/disk0s1s2_$serial_number.gz first"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    echo_text "Dumping /dev/disk0s1s2, this will take a long time"
    DATA_DEV=$(detect_data_partition)
    [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
    echo_text "Data partition: $DATA_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt2 > /dev/null 2>&1 || true"
    "${SSH_CMD[@]}" "dd if=$DATA_DEV bs=64k | gzip -1 -" | dd of=userdata/disk/disk0s1s2_$serial_number.gz bs=64k
    echo_text "/dev/disk0s1s2 dumped as userdata/disk/disk0s1s2_$serial_number.gz"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'restore-disk0s1s2' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    serial_number=$("${SSH_CMD[@]}" "/usr/sbin/ioreg -l | grep IOPlatformSerialNumber | sed 's/.*IOPlatformSerialNumber\" = \"\(.*\)\"/\1/' | cut -d '\"' -f4")
    if [ ! -s userdata/disk/disk0s1s2_$serial_number.gz ]; then
        echo_error "userdata/disk/disk0s1s2_$serial_number.gz not found"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    DATA_DEV=$(detect_data_partition)
    [ -z "$DATA_DEV" ] && { echo_error "Cannot find data partition device"; exit 1; }
    echo_text "Data partition: $DATA_DEV"
    "${SSH_CMD[@]}" "/sbin/umount /mnt2 > /dev/null 2>&1 || true"
    dd if=userdata/disk/disk0s1s2_$serial_number.gz bs=64k | "${SSH_CMD[@]}" "gzip -d | dd of=$DATA_DEV bs=64k"
    echo_text "userdata/disk/disk0s1s2_$serial_number.gz restored to device"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'brute-force' ]; then
    echo_warn "Only compatible with iOS 7-8!"
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
    sleep 10
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    SYS_DEV=$(detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    if ! "${SSH_CMD[@]}" "test -e /mnt2/tmp"; then
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems || true"
    fi
    "${SSH_CMD[@]}" "/usr/bin/trollstoreinstaller ${trollstore_app}"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'reset' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    "${SSH_CMD[@]}" "/usr/sbin/nvram oblit-inprogress=5"
    echo_text "Device should show a progress bar and erase all data after rebooting"
    echo_text "If running this command by mistake, click [Clear NVRAM] or SSH into device, run /usr/sbin/nvram -c"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'erase-setup' ]; then
    echo_warn "This feature is only for hello screen devices, on iOS 10+ the device will be erased, and on iOS 11.3+ system snapshot will be renamed to orig-fs, proceed at your own risk"
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit"
    sleep 10
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    ramdisk_major_version=${ramdisk_version%%.*}

    # 优先看 /mnt1 是否已挂载（mount_filesystems 可能已经挂好）
    if "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        system_partition=$(detect_system_partition)
    else
        system_partition=$(detect_system_partition)
        if [ -z "$system_partition" ]; then
            echo_error "Cannot find system partition device"
            killall iproxy > /dev/null 2>&1 || true
            if [ "$(uname)" = 'Linux' ]; then
                echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'disable-otareset' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" == 'disable-ota' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'disable-reset' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" == 'disable-thermalmonitord' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" == 'remove-icloud' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'skip-setup' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'update-time' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    "${SSH_CMD[@]}" "date -s @$(date +%s)"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'clear-nvram' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    echo_text "/usr/sbin/nvram -c"
    "${SSH_CMD[@]}" "/usr/sbin/nvram -c"
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'get-version' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    ramdisk_version=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    ramdisk_major_version=${ramdisk_version%%.*}

    # 优先看 /mnt1 是否已挂载（mount_filesystems 可能已经挂好）
    if "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        system_partition=$(detect_system_partition)
    else
        system_partition=$(detect_system_partition)
        if [ -z "$system_partition" ]; then
            echo_error "Cannot find system partition device"
            killall iproxy > /dev/null 2>&1 || true
            if [ "$(uname)" = 'Linux' ]; then
                echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit
    fi
    device_build_version=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    echo_text "Device Version: "$device_version" ("$device_build_version")"
    rm -f SystemVersion.plist
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'reset-78' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    SYS_DEV=$(detect_system_partition)
    if [ -z "$SYS_DEV" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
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
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'dump-baseband' ]; then
    # ===== Linux usbmuxd 重启 =====
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi

    # ===== 启动 iproxy =====
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    # ===== SSH 连接检测 =====
    if ! "${SSH_CMD[@]}" "true" > /dev/null 2>&1; then
        echo_error "Cannot connect to device via SSH. Is the ramdisk booted?"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # ===== 设备信息检测 =====
    echo_text "Getting device information..."
    deviceid=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r')
    device_vers=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    device_ecid=$("${SSH_CMD[@]}" "ioreg -l 2>/dev/null | grep -m1 IOPlatformSerialNumber | sed 's/.*\"IOPlatformSerialNumber\" = \"\\(.*\\)\"/\\1/'" | tr -d '\r')
    [ -z "$device_ecid" ] && device_ecid="unknown"

    echo_text "Device: $deviceid  iOS: $device_vers  ECID/SN: $device_ecid"

    # ===== iPod 拦截（无基带）=====
    case "$deviceid" in
        iPod* )
            echo_error "iPod devices have no baseband modem. Cannot dump baseband."
            echo_error "This feature is only for iPhone and cellular iPad."
            killall iproxy > /dev/null 2>&1 || true
            if [ "$(uname)" = 'Linux' ]; then
                echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
            fi
            exit 1
            ;;
    esac

    # ===== 基带代号映射 =====
    bb="Mav5"
    case "$deviceid" in
        iPhone3,1 )                        bb="ICE2";;
        iPhone3,2|iPhone3,3 )              bb="ICE3";;
        iPhone4,1 )                        bb="Trek";;
        iPhone5,1|iPhone5,2 )              bb="Mav5";;
        iPhone5,3|iPhone5,4 )              bb="Mav7Mav8";;
        iPad1,1 )                          bb="ICE2";;
        iPad2,1|iPad2,2|iPad2,3 )          bb="Phoenix";;
        iPad2,4|iPad2,5|iPad2,6|iPad2,7 )  bb="Phoenix";;
        iPad3,1|iPad3,2|iPad3,3 )          bb="Mav5";;
        iPad3,4|iPad3,5|iPad3,6 )          bb="Mav7Mav8";;
        * ) echo_warn "Unknown device $deviceid, using default baseband code $bb";;
    esac
    echo_text "Baseband code: $bb"

    # ===== 挂载 =====
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist" 2>/dev/null; then
        echo_text "Mounting filesystems..."
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems 2>/dev/null || mount.sh pv 2>/dev/null || true"
    fi

    if ! "${SSH_CMD[@]}" "test -d /mnt1/System"; then
        echo_error "Failed to mount /mnt1 (system partition)"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    if ! "${SSH_CMD[@]}" "test -d /mnt2/mobile"; then
        echo_error "Failed to mount /mnt2 (data partition)"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # 确保 /mnt2/tmp 存在
    "${SSH_CMD[@]}" "mkdir -p /mnt2/tmp"

    root="/mnt1/"
    root2="/"
    temp="/mnt2/tmp"

    echo_text "Creating baseband archive..."

    # ===== 版本分支提取 =====
    case "$device_vers" in
        5* )
            # iOS 5：/usr/standalone/firmware/<bb>-personalized.zip
            zip_path="${root}usr/standalone/firmware/${bb}-personalized.zip"
            if ! "${SSH_CMD[@]}" "test -f ${zip_path}"; then
                echo_error "Cannot find ${zip_path} on device"
                killall iproxy > /dev/null 2>&1 || true
                if [ "$(uname)" = 'Linux' ]; then
                    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
                fi
                exit 1
            fi
            "${SCP_CMD[@]}" "root@127.0.0.1:${zip_path}" .
            mkdir -p "usr/local/standalone/firmware/Baseband/$bb"
            cp "${bb}-personalized.zip" "usr/local/standalone/firmware/Baseband/$bb/"
            ;;
        6* )
            # iOS 6：/usr/local/standalone/firmware/Baseband/<bb>/<bb>-personalized.zip
            zip_path="${root}usr/local/standalone/firmware/Baseband/${bb}/${bb}-personalized.zip"
            if ! "${SSH_CMD[@]}" "test -f ${zip_path}"; then
                echo_error "Cannot find ${zip_path} on device"
                killall iproxy > /dev/null 2>&1 || true
                if [ "$(uname)" = 'Linux' ]; then
                    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
                fi
                exit 1
            fi
            "${SCP_CMD[@]}" "root@127.0.0.1:${zip_path}" .
            mkdir -p "usr/local/standalone/firmware/Baseband/$bb"
            cp "${bb}-personalized.zip" "usr/local/standalone/firmware/Baseband/$bb/"
            ;;
        * )
            # iOS 7+：tar 整个 /usr/local/standalone/firmware
            if ! "${SSH_CMD[@]}" "test -d ${root2}usr/local/standalone/firmware"; then
                echo_error "Cannot find /usr/local/standalone/firmware on device"
                killall iproxy > /dev/null 2>&1 || true
                if [ "$(uname)" = 'Linux' ]; then
                    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
                fi
                exit 1
            fi

            "${SSH_CMD[@]}" "cd $root && tar -cvf $temp/baseband.tar ${root2}usr/local/standalone/firmware" || {
                echo_error "tar failed on device"
                killall iproxy > /dev/null 2>&1 || true
                if [ "$(uname)" = 'Linux' ]; then
                    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
                fi
                exit 1
            }

            "${SCP_CMD[@]}" "root@127.0.0.1:$temp/baseband.tar" .
            if [ ! -s baseband.tar ]; then
                echo_error "Dumping baseband tar failed. Please run the script again"
                echo_error "* If your device is on iOS 9 or newer, make sure to set the version of the SSH ramdisk correctly."
                killall iproxy > /dev/null 2>&1 || true
                if [ "$(uname)" = 'Linux' ]; then
                    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
                fi
                exit 1
            fi
            tar -xvf baseband.tar -C .
            rm -f baseband.tar

            if [ ! -d "usr/local/standalone/firmware/Baseband/$bb" ]; then
                echo_error "Baseband directory usr/local/standalone/firmware/Baseband/$bb not found in dumped tar"
                ls -la usr/local/standalone/firmware/Baseband/ 2>&1 || true
                killall iproxy > /dev/null 2>&1 || true
                if [ "$(uname)" = 'Linux' ]; then
                    echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
                fi
                exit 1
            fi

            pushd "usr/local/standalone/firmware/Baseband/$bb" >/dev/null
            zip -r0 "${bb}-personalized.zip" *
            unzip "${bb}-personalized.zip"
            popd >/dev/null
            ;;
    esac

    # iPhone 4S 特殊：基带 zip 也放一份到 usr/standalone/firmware
    if [ "$deviceid" = "iPhone4,1" ]; then
        mkdir -p usr/standalone/firmware
        cp "usr/local/standalone/firmware/Baseband/$bb/${bb}-personalized.zip" "usr/standalone/firmware/" 2>/dev/null || true
    fi

    # 清理设备端临时文件
    "${SSH_CMD[@]}" "rm -f $temp/baseband.tar" > /dev/null 2>&1 || true

    # ===== 打包 =====
    tar -cvf "baseband-${device_ecid}.tar" usr
    echo_text "Done! Baseband files saved to baseband-${device_ecid}.tar"

    # ===== 清理 =====
    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'install-bootstrap789' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    check_jelbrek
    echo_text "Please read the message below:"
    echo_warn "This will install the jailbreak bootstrap with Cydia/Melder installed to your device."
    echo_warn "Do NOT continue if your device is not a 64-bit device on iOS 7/8/9! Also do this at your own risk."
    echo_warn "You might also need your device to be freshly restored/erased and never booted for this to work."
    echo_warn "Waiting 10s to proceed, Click [Exit Task] to cancel operation if you want to quit..."
    sleep 10
    "${SSH_CMD[@]}" "/sbin/mount_hfs /dev/disk0s1s1 /mnt1; /sbin/mount_hfs /dev/disk0s1s2 /mnt2"
    device_vers=$("${SSH_CMD[@]}" "sw_vers -productVersion")
    vers_major=${device_vers%%.*}
    case $device_vers in
        [789].* ) :;;
        * )
            echo_text "iOS version does not seem to be in the supported range. Cannot continue."
            "${SSH_CMD[@]}" "reboot"
            exit 0
        ;;
    esac
    cp resources/sshtars/jailbreak/freeze.tar.gz .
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'install-untether7' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    echo_text "Please read the message below:"
    echo_warn "This will install the iOS 7 untether for your device and iOS version. Make sure that bootstrap is already installed."
    echo_warn "Do NOT continue if your device is not on iOS 7! Also do this at your own risk."
    check_jelbrek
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'install-openssh' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    echo_text "Please read the message below:"
    echo_warn "This will install files for OpenSSH to your device. Make sure that your device is jailbroken, and filesystems are already mounted."
    echo_warn "Do NOT continue if your device is not jailbroken. Also do this at your own risk."
    echo_text "Waiting 5s..."
    sleep 6
    check_jelbrek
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
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'gestalt-bypass' ]; then
    # ===== Linux usbmuxd 重启 =====
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi

    # ===== 启动 iproxy =====
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    # ===== SSH 连通性 =====
    if ! "${SSH_CMD[@]}" "true" > /dev/null 2>&1; then
        echo_error "Cannot connect to device via SSH. Is the ramdisk booted?"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # ===== 读取版本 =====
    vers=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    vers_maj=${vers%%.*}
    vers_min=$(echo "$vers" | cut -d. -f2)
    vers_min=${vers_min:-0}
    echo_text "iOS version: $vers"

    if [ "$vers_maj" -lt 15 ]; then
        echo_error "MobileGestalt bypass is only supported on iOS 15.0 and later."
        echo_error "Your device is on iOS $vers."
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    if [ "$vers_maj" -gt 18 ] || { [ "$vers_maj" -eq 18 ] && [ "$vers_min" -gt 5 ]; }; then
        patcher="hactivate/gestaltpatcher2"
    else
        patcher="hactivate/gestaltpatcher"
    fi
    patcher_path="$DIR/resources/$patcher"

    if [ ! -x "$patcher_path" ]; then
        echo_error "Missing patcher binary: $patcher_path"
        echo_error "Compile it and place it under resources/ first."
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "Using patcher: $patcher"

    # ===== 挂载 =====
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist" 2>/dev/null; then
        echo_text "Mounting filesystems..."
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems 2>/dev/null || mount.sh pv 2>/dev/null || true"
    fi
    if ! "${SSH_CMD[@]}" "test -d /mnt2/mobile"; then
        echo_error "Failed to mount /mnt2 (data partition)"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # ===== 定位 MobileGestalt.plist =====
    plist_path=$("${SSH_CMD[@]}" '
        for p in \
            /mnt2/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist \
            /mnt2/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist \
            /mnt2/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist; do
            [ -f "$p" ] && echo "$p" && break
        done
    ' | tr -d '\r')

    if [ -z "$plist_path" ]; then
        echo_error "Cannot find com.apple.MobileGestalt.plist on device"
        echo_error "Tried:"
        echo_code "/mnt2/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist"
        echo_code "/mnt2/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "MobileGestalt plist: $plist_path"

    # ===== 记录原所有者（patcher 原子写入会把它改成 root:wheel）=====
    plist_ls=$("${SSH_CMD[@]}" "ls -ln '$plist_path'" | tr -d '\r')
    orig_owner=$(echo "$plist_ls" | awk '{print $3":"$4}')
    [ -z "$orig_owner" ] && orig_owner="mobile:mobile"
    echo_text "Original owner: $orig_owner"

    # ===== 备份 =====
    "${SSH_CMD[@]}" "cp -p '$plist_path' '${plist_path}.bak'" || {
        echo_error "Failed to backup MobileGestalt.plist"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    }
    echo_text "Backup: ${plist_path}.bak"

    # ===== 上传 patcher 到 /tmp =====
    echo_text "Uploading $patcher to /tmp..."
    "${SCP_CMD[@]}" "$patcher_path" root@127.0.0.1:/tmp/ || {
        echo_error "SCP failed"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    }

    # ===== 加权限 =====
    "${SSH_CMD[@]}" "chmod 755 /tmp/$patcher" || {
        echo_error "chmod failed"
        "${SSH_CMD[@]}" "rm -f /tmp/$patcher" > /dev/null 2>&1 || true
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    }

    # ===== 运行（ramdisk 里是 root，直接 ./ 不需要 echo "$linuxPassword" | sudo -S）=====
    echo_text "Running $patcher on $plist_path..."
    if ! "${SSH_CMD[@]}" "cd /tmp && ./$patcher '$plist_path'"; then
        echo_error "Patcher execution failed"
        echo_warn "Restoring backup..."
        "${SSH_CMD[@]}" "cp -p '${plist_path}.bak' '$plist_path'" || true
        "${SSH_CMD[@]}" "rm -f /tmp/$patcher" > /dev/null 2>&1 || true
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # ===== 恢复所有者（原子写入会变成 root:wheel）=====
    echo_text "Restoring owner to $orig_owner..."
    "${SSH_CMD[@]}" "chown $orig_owner '$plist_path'" 2>/dev/null \
        || echo_warn "chown failed, plist owner may be root:wheel — mobilegestaltd may still work"

    # ===== 清理 =====
    "${SSH_CMD[@]}" "rm -f /tmp/$patcher" > /dev/null 2>&1 || true

    echo_text "MobileGestalt patched successfully"
    echo_warn "Reboot the device to apply changes"

    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'dump-sim' ]; then
    echo_warn "SIM dump works on iOS 12-14, on iOS 15+/iOS 11- it could possible success but not 100%"
    sleep 3
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    if ! "${SSH_CMD[@]}" "true" > /dev/null 2>&1; then
        echo_error "Cannot connect to device via SSH. Is the ramdisk booted?"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    sim_vers=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    sim_vers_maj=${sim_vers%%.*}
    echo_text "iOS version: $sim_vers"
    if [ "$sim_vers_maj" -lt 12 ] || [ "$sim_vers_maj" -gt 14 ]; then
        echo_error "SIM dump is only tested on iOS 12-14. Detected: $sim_vers"
        echo_error "You can still try, but results may be incomplete or device-incompatible."
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    if ! "${SSH_CMD[@]}" "test -d /mnt2/containers/Data/System"; then
        echo_text "Mounting data partition..."
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems 2>/dev/null || mount.sh pv 2>/dev/null || true"
    fi
    if ! "${SSH_CMD[@]}" "test -d /mnt2/containers/Data/System"; then
        echo_error "Failed to mount /mnt2 (data partition)"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    device_tag=""
    device_tag=$("$bin"/ideviceinfo -k SerialNumber 2>/dev/null | tr -d '[:space:]' || true)
    if [ -z "$device_tag" ]; then
        device_tag=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r,/')
    fi
    [ -z "$device_tag" ] && device_tag="unknown"
    echo_text "Device tag: $device_tag"

    sim_dir="userdata/sim/${device_tag}"
    mkdir -p "$sim_dir"
    echo_text "Output directory: $sim_dir/"

    # ----- 1. lockdown data_ark.plist -----
    echo_text "Dumping lockdown data_ark.plist..."
    dump_lockdown_path=""
    if "${SSH_CMD[@]}" "test -f /mnt2/root/Library/Lockdown/data_ark.plist"; then
        dump_lockdown_path="/mnt2/root/Library/Lockdown/data_ark.plist"
    elif "${SSH_CMD[@]}" "test -f /mnt2/private/var/root/Library/Lockdown/data_ark.plist"; then
        dump_lockdown_path="/mnt2/private/var/root/Library/Lockdown/data_ark.plist"
    fi
    if [ -n "$dump_lockdown_path" ]; then
        "${SCP_CMD[@]}" "root@127.0.0.1:${dump_lockdown_path}" "$sim_dir/lockdown_data_ark.plist" \
            || echo_warn "SCP failed: lockdown_data_ark.plist"
    else
        echo_error "lockdown data_ark.plist not found at either candidate path"
    fi

    # ----- 2. internal data_ark.plist -----
    echo_text "Dumping internal data_ark.plist..."
    dump_internal_path=$("${SSH_CMD[@]}" "ls /mnt2/containers/Data/System/*/Library/internal/data_ark.plist 2>/dev/null | head -1" | tr -d '\r')
    if [ -n "$dump_internal_path" ]; then
        echo_text "  found: $dump_internal_path"
        "${SCP_CMD[@]}" "root@127.0.0.1:${dump_internal_path}" "$sim_dir/internal_data_ark.plist" \
            || echo_warn "SCP failed: internal_data_ark.plist"
    else
        echo_error "internal data_ark.plist not found"
        echo_error "tried: /mnt2/containers/Data/System/*/Library/internal/data_ark.plist"
    fi

    # ----- 3. activation_record.plist -----
    echo_text "Dumping activation_record.plist..."
    dump_actrec_path=$("${SSH_CMD[@]}" "ls /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist 2>/dev/null | head -1" | tr -d '\r')
    if [ -n "$dump_actrec_path" ]; then
        echo_text "  found: $dump_actrec_path"
        "${SCP_CMD[@]}" "root@127.0.0.1:${dump_actrec_path}" "$sim_dir/activation_record.plist" \
            || echo_warn "SCP failed: activation_record.plist"
    else
        echo_error "activation_record.plist not found"
        echo_error "tried: /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist"
    fi

    # ----- 结果汇总 -----
    dump_ok=0
    for f in lockdown_data_ark.plist internal_data_ark.plist activation_record.plist; do
        if [ -s "$sim_dir/$f" ]; then
            echo_text "  ✓ $f ($(du -h "$sim_dir/$f" | cut -f1))"
            dump_ok=$((dump_ok + 1))
        else
            echo_error "  ✗ $f (missing or empty)"
        fi
    done

    if [ "$dump_ok" -eq 3 ]; then
        echo_text "SIM dump complete: $sim_dir/"
    else
        echo_warn "SIM dump incomplete ($dump_ok/3 files dumped)"
    fi

    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
elif [ "$1" = 'restore-sim' ]; then
    echo_warn "SIM restore works on iOS 12-14, on iOS 15+/iOS 11- it could possible success but not 100%"
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    if ! "${SSH_CMD[@]}" "true" > /dev/null 2>&1; then
        echo_error "Cannot connect to device via SSH. Is the ramdisk booted?"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    sim_vers=$("${SSH_CMD[@]}" "sw_vers -productVersion" | tr -d '\r')
    sim_vers_maj=${sim_vers%%.*}
    echo_text "iOS version: $sim_vers"
    if [ "$sim_vers_maj" -lt 12 ] || [ "$sim_vers_maj" -gt 14 ]; then
        echo_error "SIM restore is only tested on iOS 12-14. Detected: $sim_vers"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    device_tag=""
    device_tag=$("$bin"/ideviceinfo -k SerialNumber 2>/dev/null | tr -d '[:space:]' || true)
    if [ -z "$device_tag" ]; then
        device_tag=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r,/')
    fi
    [ -z "$device_tag" ] && device_tag="unknown"
    echo_text "Device tag: $device_tag"

    sim_dir="userdata/sim/${device_tag}"
    if [ ! -d "$sim_dir" ]; then
        echo_error "No SIM dump found at $sim_dir/"
        echo_error "Run 'dump-sim' first."
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # ----- 前置检查 -----
    restore_ok=0
    for f in lockdown_data_ark.plist internal_data_ark.plist activation_record.plist; do
        if [ -s "$sim_dir/$f" ]; then
            restore_ok=$((restore_ok + 1))
        else
            echo_error "Missing: $sim_dir/$f"
        fi
    done
    if [ "$restore_ok" -lt 1 ]; then
        echo_error "No valid SIM files found in $sim_dir/"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "Found $restore_ok file(s) to restore in $sim_dir/"

    if ! "${SSH_CMD[@]}" "test -d /mnt2/containers/Data/System"; then
        echo_text "Mounting data partition..."
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems 2>/dev/null || mount.sh pv 2>/dev/null || true"
    fi
    if ! "${SSH_CMD[@]}" "test -d /mnt2/containers/Data/System"; then
        echo_error "Failed to mount /mnt2 (data partition)"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    echo_warn "This will overwrite the device's current SIM/activation data."
    echo_warn "Waiting 10s to proceed (Ctrl+C to abort)..."
    sleep 10

    # ----- 1. lockdown data_ark.plist -----
    echo_text "Restoring lockdown data_ark.plist..."
    if [ -s "$sim_dir/lockdown_data_ark.plist" ]; then
        restore_lockdown_path=""
        if "${SSH_CMD[@]}" "test -f /mnt2/root/Library/Lockdown/data_ark.plist"; then
            restore_lockdown_path="/mnt2/root/Library/Lockdown/data_ark.plist"
        elif "${SSH_CMD[@]}" "test -f /mnt2/private/var/root/Library/Lockdown/data_ark.plist"; then
            restore_lockdown_path="/mnt2/private/var/root/Library/Lockdown/data_ark.plist"
        fi
        if [ -n "$restore_lockdown_path" ]; then
            # 先备份原文件
            "${SSH_CMD[@]}" "cp -p '${restore_lockdown_path}' '${restore_lockdown_path}.bak' 2>/dev/null || true"
            # 先上传到 /mnt2/tmp 再 mv（SCP 直接覆盖可能失败）
            "${SCP_CMD[@]}" "$sim_dir/lockdown_data_ark.plist" root@127.0.0.1:/mnt2/tmp/ \
                || echo_warn "SCP failed: lockdown_data_ark.plist"
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/lockdown_data_ark.plist '${restore_lockdown_path}'" \
                || echo_warn "mv failed: lockdown_data_ark.plist"
        else
            echo_error "lockdown data_ark.plist not found at either candidate path"
        fi
    else
        echo_warn "Skipping lockdown_data_ark.plist (not present in dump)"
    fi

    # ----- 2. internal data_ark.plist -----
    echo_text "Restoring internal data_ark.plist..."
    if [ -s "$sim_dir/internal_data_ark.plist" ]; then
        restore_internal_path=$("${SSH_CMD[@]}" "ls /mnt2/containers/Data/System/*/Library/internal/data_ark.plist 2>/dev/null | head -1" | tr -d '\r')
        if [ -z "$restore_internal_path" ]; then
            # 路径不存在，尝试从 backup-activation 里找到的容器目录推断
            container_dir=$("${SSH_CMD[@]}" "ls -d /mnt2/containers/Data/System/*/Library/ 2>/dev/null | head -1" | tr -d '\r')
            if [ -n "$container_dir" ]; then
                restore_internal_path="${container_dir}internal/data_ark.plist"
            fi
        fi
        if [ -n "$restore_internal_path" ]; then
            echo_text "  target: $restore_internal_path"
            "${SSH_CMD[@]}" "mkdir -p \"$(dirname "$restore_internal_path")\""
            "${SCP_CMD[@]}" "$sim_dir/internal_data_ark.plist" root@127.0.0.1:/mnt2/tmp/ \
                || echo_warn "SCP failed: internal_data_ark.plist"
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/internal_data_ark.plist '${restore_internal_path}'" \
                || echo_warn "mv failed: internal_data_ark.plist"
        else
            echo_error "Cannot determine target path for internal_data_ark.plist"
        fi
    else
        echo_warn "Skipping internal_data_ark.plist (not present in dump)"
    fi

    # ----- 3. activation_record.plist -----
    echo_text "Restoring activation_record.plist..."
    if [ -s "$sim_dir/activation_record.plist" ]; then
        restore_actrec_path=$("${SSH_CMD[@]}" "ls /mnt2/containers/Data/System/*/Library/activation_records/activation_record.plist 2>/dev/null | head -1" | tr -d '\r')
        if [ -z "$restore_actrec_path" ]; then
            restore_actrec_path=$("${SSH_CMD[@]}" "ls /mnt2/containers/Data/System/*/Library/activation_records/*_record.plist 2>/dev/null | head -1" | tr -d '\r')
        fi
        if [ -z "$restore_actrec_path" ]; then
            container_dir=$("${SSH_CMD[@]}" "ls -d /mnt2/containers/Data/System/*/Library/ 2>/dev/null | head -1" | tr -d '\r')
            if [ -n "$container_dir" ]; then
                restore_actrec_path="${container_dir}activation_records/activation_record.plist"
            fi
        fi
        if [ -n "$restore_actrec_path" ]; then
            echo_text "  target: $restore_actrec_path"
            "${SSH_CMD[@]}" "mkdir -p \"$(dirname "$restore_actrec_path")\""
            "${SCP_CMD[@]}" "$sim_dir/activation_record.plist" root@127.0.0.1:/mnt2/tmp/ \
                || echo_warn "SCP failed: activation_record.plist"
            "${SSH_CMD[@]}" "mv -vf /mnt2/tmp/activation_record.plist '${restore_actrec_path}'" \
                || echo_warn "mv failed: activation_record.plist"
        else
            echo_error "Cannot determine target path for activation_record.plist"
        fi
    else
        echo_warn "Skipping activation_record.plist (not present in dump)"
    fi

    # ----- 清理 -----
    "${SSH_CMD[@]}" "rm -f /mnt2/tmp/lockdown_data_ark.plist /mnt2/tmp/internal_data_ark.plist /mnt2/tmp/activation_record.plist 2>/dev/null || true"

    echo_warn ""
    echo_warn "SIM restore finished."
    echo_warn "Notes:"
    echo_warn "  - If mobileactivationd doesn't reload automatically, reboot the device"
    echo_warn "  - Backup of original files: /mnt2/.../*.bak (if cp -p succeeded)"
    echo_warn "  - SIM/IMEI may or may not work depending on baseband state"

    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'erase-setup-test-branch' ]; then
    echo_warn "======================================================================"
    echo_warn " SUPER MOTHRFKKING DANGEROUS ACT DETECTED!!!!!"
    echo_warn " erase-setup-test-branch"
    echo_warn " Test branch for erase-setup on iOS 12.4.5 ~ 14.8.1"
    echo_warn " The original Erase Setup refuses these versions (12.4.5+/12.5+/13.3+/14.x)"
    echo_warn " This option has 99% of chance to bootloop"
    echo_warn " Backup your data before doing it, BACK IT UP, I'M SERIIIIIOOOOUUUSS!!"
    echo_warn " Once a bootloop occurs, save your device via [Bootloop Rescue] + Your former backup"
    echo_warn " Waiting 1 minute to continue..."
    echo_warn "======================================================================"
    sleep 60

    # ===== Linux usbmuxd 重启 =====
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi

    # ===== 启动 iproxy =====
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    # ===== SSH 连通性检查 =====
    if ! "${SSH_CMD[@]}" "true" > /dev/null 2>&1; then
        echo_error "Cannot connect to device via SSH. Is the ramdisk booted?"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # ===== 挂载系统分区 =====
    system_partition=$(detect_system_partition)
    if [ -z "$system_partition" ]; then
        echo_error "Cannot find system partition device"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    echo_text "System partition: $system_partition"

    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        "${SSH_CMD[@]}" "/sbin/mount_apfs $system_partition /mnt1 || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        "${SSH_CMD[@]}" "/sbin/mount_hfs $system_partition /mnt1 2>&1 | grep -v 'Could not create property for re-key environment check' || true"
    fi
    if ! "${SSH_CMD[@]}" "test -f /mnt1/System/Library/CoreServices/SystemVersion.plist"; then
        echo_error "Failed to mount /mnt1"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    # ===== 读取设备真实版本 =====
    "${SCP_CMD[@]}" root@127.0.0.1:/mnt1/System/Library/CoreServices/SystemVersion.plist . || true
    if [ ! -s SystemVersion.plist ]; then
        echo_error "Cannot read SystemVersion.plist"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi
    device_version=$(grep -A1 '<key>ProductVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    device_build=$(grep -A1 '<key>ProductBuildVersion</key>' SystemVersion.plist | grep '<string>' | sed -E 's/.*<string>([^<]+)<\/string>.*/\1/')
    rm -f SystemVersion.plist
    device_major_version=$(echo "$device_version" | cut -d. -f1)
    device_minor_version=$(echo "$device_version" | cut -d. -f2)
    device_patch_version=$(echo "$device_version" | cut -d. -f3); device_patch_version=${device_patch_version:-0}
    echo_text "Device Version: $device_version ($device_build)"

    # ===== 版本范围检查：12.4.5 ~ 14.8.1 =====
    # 判断 >= 12.4.5
    ver_ge_lower=0
    if [ "$device_major_version" -gt 12 ]; then
        ver_ge_lower=1
    elif [ "$device_major_version" -eq 12 ]; then
        if [ "$device_minor_version" -gt 4 ]; then
            ver_ge_lower=1
        elif [ "$device_minor_version" -eq 4 ] && [ "$device_patch_version" -ge 5 ]; then
            ver_ge_lower=1
        fi
    fi
    # 判断 <= 14.8.1
    ver_le_upper=0
    if [ "$device_major_version" -lt 14 ]; then
        ver_le_upper=1
    elif [ "$device_major_version" -eq 14 ]; then
        if [ "$device_minor_version" -lt 8 ]; then
            ver_le_upper=1
        elif [ "$device_minor_version" -eq 8 ] && [ "$device_patch_version" -le 1 ]; then
            ver_le_upper=1
        fi
    fi

    if [ "$ver_ge_lower" != "1" ] || [ "$ver_le_upper" != "1" ]; then
        echo_error "Out of test range (12.4.5 ~ 14.8.1). Detected: $device_version"
        echo_error "For iOS <= 12.4.4, use 'erase-setup' instead."
        echo_error "For iOS > 14.8.1, this test branch is not yet verified."
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    echo_text "Version $device_version is in test range (12.4.5 ~ 14.8.1)"

    # ===== 测试模式确认 =====
    echo_warn ""
    echo_warn "About to perform on $device_version:"
    echo_warn "  1. rm -rf /mnt1/Applications/Setup.app"
    echo_warn "  2. nvram oblit-inprogress=5   (WILL WIPE data on next boot)"
    echo_warn "  3. rename system snapshot to orig-fs  (iOS 11.3+)"
    echo_warn ""
    echo_warn "If it bootloops, restore via DFU + iTunes/Finder."
    echo_warn "Proceeding in 10s (Ctrl+C to abort)..."
    sleep 10

    # ===== 删除 Setup.app =====
    if "${SSH_CMD[@]}" "test -d /mnt1/Applications/Setup.app"; then
        echo_text "Removing /mnt1/Applications/Setup.app"
        "${SSH_CMD[@]}" "mv /mnt1/Applications/Setup.app /mnt1/Applications/Setup.app.bak"
    else
        echo_warn "Setup.app not found at /mnt1/Applications/Setup.app (already removed?)"
    fi

    # ===== 设 oblit-inprogress=5（iOS 10+ 绝对必要）=====
    echo_text "Setting oblit-inprogress=5"
    "${SSH_CMD[@]}" "/usr/sbin/nvram oblit-inprogress=5" || echo_warn "nvram oblit-inprogress=5 failed"

    # ===== 重命名 snapshot（iOS 11.3+）=====
    if [ "$device_major_version" -ge 11 ] && [ "$device_minor_version" -ge 3 ] || [ "$device_major_version" -gt 11 ]; then
        echo_text "Checking system snapshot..."
        system_snapshot=$("${SSH_CMD[@]}" "/usr/bin/snaputil -l /mnt1 2>/dev/null | head -1" | tr -d '\r')
        echo_text "  Current snapshot: ${system_snapshot:-<none>}"
        if [ -n "$system_snapshot" ] && [ "$system_snapshot" != "orig-fs" ]; then
            echo_text "  Renaming snapshot to orig-fs..."
            "${SSH_CMD[@]}" "/usr/bin/snaputil -n \"$system_snapshot\" orig-fs /mnt1" \
                || echo_warn "snaputil rename failed"
        else
            echo_text "  Snapshot already orig-fs or none present"
        fi
    fi

    # ===== 收尾 =====
    echo_warn ""
    echo_warn "======================================================================"
    echo_warn "erase-setup-test-branch finished"
    echo_warn "Next steps:"
    echo_warn "  1. Reboot device manually (oblit-inprogress=5 will trigger data wipe)"
    echo_warn "     Run: sshcommand.sh reboot  (or ssh in and /sbin/reboot)"
    echo_warn "  2. If device boots to Home Screen: SUCCESS (bypass worked)"
    echo_warn "  3. If device bootloops: FAIL — restore via [Bootloop Rescue]"
    echo_warn "  4. Report result to developer for follow-up"
    echo_warn "  5. Please file me an issue about FULL logs and descriptions!"
    echo_warn "  THANK YOU FOR YOUR TESTING!! It would be great if it really succeeded"
    echo_warn "======================================================================"

    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
elif [ "$1" = 'dump-logs' ]; then
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S systemctl stop usbmuxd > /dev/null 2>&1 || true
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        sleep .1
        echo "$linuxPassword" | sudo -S usbmuxd -pf > /dev/null 2>&1 &
        sleep .1
    fi
    "$bin"/iproxy 2222 22 > /dev/null 2>&1 &
    sleep 1

    if ! "${SSH_CMD[@]}" "true" > /dev/null 2>&1; then
        echo_error "Cannot connect to device via SSH. Is the ramdisk booted?"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    if ! "${SSH_CMD[@]}" "test -d /mnt2/mobile"; then
        echo_text "Mounting data partition..."
        "${SSH_CMD[@]}" "/usr/bin/mount_filesystems 2>/dev/null || mount.sh pv 2>/dev/null || true"
    fi
    if ! "${SSH_CMD[@]}" "test -d /mnt2/mobile"; then
        echo_error "Failed to mount /mnt2 (data partition)"
        killall iproxy > /dev/null 2>&1 || true
        if [ "$(uname)" = 'Linux' ]; then
            echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
        fi
        exit 1
    fi

    device_tag=""
    device_tag=$("$bin"/ideviceinfo -k SerialNumber 2>/dev/null | tr -d '[:space:]' || true)
    if [ -z "$device_tag" ]; then
        device_tag=$("${SSH_CMD[@]}" 'for f in /iPhone* /iPod* /iPad*; do [ -f "$f" ] && echo "${f#/}" && break; done' | tr -d '\r,/')
    fi
    [ -z "$device_tag" ] && device_tag="unknown"
    echo_text "Device tag: $device_tag"

    logs_dir="userdata/logs/${device_tag}"
    mkdir -p "$logs_dir"

    # 已知的日志路径候选（iOS 12-14）
    # - Crash logs: mobile 和 root 各有一份
    # - Panic logs: mobile/root 各自的 CrashReporter/Panics/
    # - System log: /private/var/log/ (iOS 12 是 asl 文本，iOS 13+ 是 unified log)
    # - iOS 13+: centralized /private/var/log/CrashReporter/
    candidates=(
        "mobile/Library/Logs/CrashReporter"
        "root/Library/Logs/CrashReporter"
        "log"
    )

    found_any=0
    for rel in "${candidates[@]}"; do
        src="/mnt2/${rel}"
        if "${SSH_CMD[@]}" "test -d '$src'"; then
            safe_name=$(echo "$rel" | tr '/' '_')
            out_sub="$logs_dir/${safe_name}"
            mkdir -p "$out_sub"
            echo_text "Dumping /private/var/${rel} ..."
            if "${SSH_CMD[@]}" "tar -cf - -C '/mnt2/$(dirname "$rel")' '$(basename "$rel")'" | tar -xf - -C "$out_sub/" --strip-components=1; then
                file_count=$(find "$out_sub" -type f 2>/dev/null | wc -l | tr -d ' ')
                size_human=$(du -sh "$out_sub" 2>/dev/null | cut -f1)
                echo_text "  → $out_sub ($file_count files, $size_human)"
                found_any=1
            else
                echo_warn "  → tar dump failed for $src"
            fi
        fi
    done

    if [ "$found_any" = "0" ]; then
        echo_warn "No standard log directories found in /mnt2"
        echo_warn "(device may have just been restored; or logs wiped)"
    fi

    # 额外：单独抓最近一份 Panic log 的名字列表，方便一眼看到有没有 panic
    echo ""
    echo_text "Searching for panic logs..."
    panic_count=$("${SSH_CMD[@]}" '
        find /mnt2/mobile/Library/Logs /mnt2/root/Library/Logs /mnt2/log 2>/dev/null | grep -c -i panic
    ' | tr -d '\r')
    if [ "$panic_count" -gt 0 ]; then
        echo_warn "Found $panic_count file(s) with 'panic' in name:"
        "${SSH_CMD[@]}" '
            find /mnt2/mobile/Library/Logs /mnt2/root/Library/Logs /mnt2/log 2>/dev/null | grep -i panic | head -20
        ' | sed 's|^|    |'
    else
        echo_text "  no panic logs found"
    fi

    echo ""
    echo_text "Full log dump: $logs_dir/"

    killall iproxy > /dev/null 2>&1 || true
    if [ "$(uname)" = 'Linux' ]; then
        echo "$linuxPassword" | sudo -S killall usbmuxd > /dev/null 2>&1 || true
    fi
    exit
fi