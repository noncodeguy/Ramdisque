#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$DIR/bin"
OS=$(uname)
OSARCH=$(uname -m)

color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

log()   { echo "${color_G}[*] ${*:-}${color_N}"; }
warn()  { echo "${color_Y}[WARNING] ${*:-}${color_N}"; }
error() { echo "${color_R}[ERROR] ${*:-}${color_N}"; }
count() { echo "${color_B} ${1}${color_N}"; }

check_rosetta2() {
    [ "$(uname -s)" = "Darwin" ] || return 0
    [ "$(uname -m)" = "arm64" ] || return 0
    log "Checking Rosetta 2 installation..."
    if ! /usr/sbin/pkgutil --pkg-info com.apple.pkg.RosettaUpdateAuto >/dev/null 2>&1; then
        [ -d /Library/Apple/usr/libexec/oah ] || return 1
    fi
    /usr/bin/arch -x86_64 /usr/bin/true >/dev/null 2>&1 || return 1
    return 0
}

if ! check_rosetta2; then
    error "Rosetta 2 is not installed. Please install it in Terminal.app via 'softwareupdate --install-rosetta --agree-to-license'"
    exit 1
fi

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

MODEL=$("$BIN/ideviceinfo" -k ProductType       2>/dev/null || true)
VERSION=$("$BIN/ideviceinfo" -k ProductVersion  2>/dev/null || true)
CHIP=$("$BIN/ideviceinfo" -k HardwarePlatform   2>/dev/null || true)
UDID=$("$BIN/ideviceinfo" -k UniqueDeviceID     2>/dev/null || true)

gotodfu() {
    local isitindfu button
    isitindfu=$("$BIN"/irecovery -q 2>/dev/null | grep MODE: || true)
    if [[ "$isitindfu" == 'MODE: DFU' ]]; then
        log "Successfully entered DFU mode!"
    else
        while true; do
            if [[ "$MODEL" == iPhone9* || "$MODEL" == iPhone10* || \
                "$MODEL" == iPhone11* || "$MODEL" == iPhone12* ]]; then
                button="Volume Down"
            else
                button="Home"
            fi
            sleep 3
            log "You need to press $button + Power for 4s, then release Power and keep holding $button for 10s"
            log "The guide will start shortly after you read the text"
            sleep 5
            log "Get prepared..."
            count "3" && sleep 1 && count "2" && sleep 1 && count "1" && sleep 1
            log "Press Power & ${button} button"
            count "4" && sleep 1 && count "3" && sleep 1 && "$BIN"/irecovery -n || true
            count "2" && sleep 1 && count "1" && sleep 1
            log "Release Power button, hold ${button} button"
            count "8" && sleep 1 && count "7" && sleep 1 && count "6" && sleep 1 && count "5" && sleep 1
            count "4" && sleep 1 && count "3" && sleep 1 && count "2" && sleep 1 && count "1" && sleep 1

            isitindfu=$("$BIN"/irecovery -q 2>/dev/null | grep MODE: || true)
            if [[ "$isitindfu" == "MODE: DFU" ]]; then
                log "Successfully entered DFU mode!"
                break
            else
                log "Failed entering DFU mode. Press Enter to restart tutorial..."
                read -s
            fi
        done
    fi
}

gotorec() {
    set +e
    ISITRECOVERY=$("$BIN"/irecovery -q | grep MODE:)
    set -e
    if [[ "$ISITRECOVERY" == 'MODE: DFU' ]]; then
        :
    else
        if [[ "$ISITRECOVERY" != 'MODE: Recovery' ]]; then
            if [[ -z "$UDID" ]]; then
                log "Failed to get UDID, is your device connected and trusted?"
                exit 1
            fi
            local mode
            while true; do
                log "Entering recovery mode..."
                "$BIN"/ideviceenterrecovery "$UDID"
                sleep 15
                log "Checking..."
                mode=$("$BIN"/irecovery -q 2>/dev/null | grep MODE: || true)
                if [[ "$mode" != "MODE: Recovery" ]]; then
                    log "Your device is not in recovery mode. Restarting tutorial..."
                    sleep 1
                    log "Wait for 10s..."
                    sleep 10
                else
                    sleep 1
                    break
                fi
            done
        fi
    fi
}

# ===== 获取设备 CPID（正常模式 / DFU / Recovery / WTF 都能拿到）=====
get_cpid() {
    local cpid=""
    # 1. irecovery 优先：DFU / Recovery / WTF 下都能读
    cpid=$("$BIN"/irecovery -q 2>/dev/null \
        | grep '^CPID:' | cut -d: -f2- | tr -d '[:space:]')
    # 2. 回退 ideviceinfo：正常模式 (HardwarePlatform)
    if [[ -z "$cpid" ]]; then
        local platform
        platform=$("$BIN"/ideviceinfo -k HardwarePlatform 2>/dev/null \
            | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
        case "$platform" in
            s5l8900*) cpid="0x8900" ;;
            s5l8720*) cpid="0x8720" ;;
            s5l8920*) cpid="0x8920" ;;
            s5l8922*) cpid="0x8922" ;;
            s5l8930*) cpid="0x8930" ;;
            s5l8940*) cpid="0x8940" ;;
            s5l8942*) cpid="0x8942" ;;
            s5l8945*) cpid="0x8945" ;;
            s5l8947*) cpid="0x8947" ;;
            s5l8950*) cpid="0x8950" ;;
            s5l8955*) cpid="0x8955" ;;
            s5l8960*) cpid="0x8960" ;;
            t7000*)   cpid="0x7000" ;;
            t7001*)   cpid="0x7001" ;;
            s8000*)   cpid="0x8000" ;;
            s8001*)   cpid="0x8001" ;;
            s8003*)   cpid="0x8003" ;;
            t8010*)   cpid="0x8010" ;;
            t8011*)   cpid="0x8011" ;;
            t8012*)   cpid="0x8012" ;;
            t8015*)   cpid="0x8015" ;;
            t8020*)   cpid="0x8020" ;;
            t8027*)   cpid="0x8027" ;;
            t8030*)   cpid="0x8030" ;;
            t8101*)   cpid="0x8101" ;;
            t8110*)   cpid="0x8110" ;;
            t8111*)   cpid="0x8111" ;;
            t8120*)   cpid="0x8120" ;;
            t8130*)   cpid="0x8130" ;;
        esac
    fi
    
    # 3. 依然为空，说明是极老的设备（如 iPod2,1），用 ProductType 强行映射
    if [[ -z "$cpid" ]]; then
        local prod
        prod=$("$BIN"/ideviceinfo -k ProductType 2>/dev/null | tr -d '[:space:]')
        case "$prod" in
            iPhone1,1|iPhone1,2|iPod1,1) cpid="0x8900" ;;
            iPod2,1) cpid="0x8720" ;;
            iPhone2,1) cpid="0x8920" ;;
            iPod3,1) cpid="0x8922" ;;
            *) ;;
        esac
    fi

    echo "$cpid"
}

# ===== 按 CPID 分发到对应脚本（exec 替换当前进程）=====
assign_and_run() {
    local archsort=""
    cpid=$(get_cpid)
    
    # 获取 CPU 架构用于兜底
    if [[ -z "$cpid" ]]; then
        local cpuarch
        cpuarch=$("$BIN"/ideviceinfo -k CPUArchitecture 2>/dev/null | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
        case "$cpuarch" in
            armv6*)   archsort="32"  ;;
            armv7*)   archsort="32"  ;;
            arm64)    archsort="64"  ;;
            arm64e)   archsort="64e" ;;
        esac
    fi

    if [[ -z "$cpid" && -z "$archsort" ]]; then
        error "Cannot detect device CPID/CPU Architecture."
        error "Connect the device in Normal / Recovery / DFU mode, then retry."
        return 1
    fi

    if [[ -n "$cpid" ]]; then
        log "Detected CPID: $cpid"
        case "$cpid" in
            # ---- A7 及以下 ----
            0x8900|0x8720|0x8920|0x8922|0x8930|0x8940|0x8942|0x8945|0x8947|0x8950|0x8955)
                log "A7-or-older (CPID $cpid) → sshrd32"
                iarch="$DIR/sshrd32.sh"
                return
                ;;
            # ---- A8 - A11 ----
            0x8960|0x7000|0x7001|0x8000|0x8001|0x8003|0x8010|0x8011|0x8012|0x8015)
                log "A8–A11 (CPID $cpid) → sshrd64"
                iarch="$DIR/sshrd64.sh"
                return
                ;;
            # ---- A12 / A13 ----
            0x8020|0x8030)
                log "A12/A13 (CPID $cpid) → sshrd64e"
                iarch="$DIR/sshrd64e.sh"
                return
                ;;
            # ---- A12X / A12Z ----
            0x8027)
                error "A12X/A12Z (CPID $cpid) is not supported."
                return 1
                ;;
            # ---- A14 及以上 ----
            0x8100|0x8101|0x8110|0x8111|0x8120|0x8130|0x8140|0x8150)
                error "A14 and later (CPID $cpid) is not supported."
                return 1
                ;;
            *)
                error "Unknown CPID: $cpid"
                return 1
                ;;
        esac
    fi

    # 如果没有拿到 CPID，但拿到了 CPU 架构，走架构分支
    if [[ -n "$archsort" ]]; then
        error "No CPID detected, falling back to CPU Architecture: $cpuarch"
        case "$archsort" in
            32)  
                log "32bit → sshrd32"
                iarch="$DIR/sshrd32.sh"
                ;;
            64)  
                log "64bit → sshrd64"
                iarch="$DIR/sshrd64.sh"
                ;;
            64e) 
                log "arm64e → sshrd64e"
                iarch="$DIR/sshrd64e.sh"
                ;;
            *)
                error "Unknown CPU architecture."
                return 1
                ;;
        esac
    else
        error "Unknown CPID and CPU architecture."
        return 1
    fi
}

# ===== 智能参数解析 =====
action=""
version=""
is_kdfu=0
is_c8a5=0
extra_args=()

# 拷贝参数数组，方便按索引解析
args=("$@")
i=0
while [[ $i -lt ${#args[@]} ]]; do
    arg="${args[$i]}"
    case "$arg" in
        --version)
            if [[ $((i+1)) -lt ${#args[@]} ]]; then
                version="${args[$((i+1))]}"
                i=$((i+2))
            else
                error "--version requires a value"
                exit 1
            fi
            ;;
        --kdfu)
            is_kdfu=1
            i=$((i+1))
            ;;
        --c8a5)
            is_c8a5=1    # <--- 改为保存标记，不在这里直接修改 is_kdfu
            i=$((i+1))
            ;;
        boot|make-force|make|dfu|clear|liter8check|kdfucheck|exitrec|erasedfu|GiveMeDaEasterEgg676767)
            if [[ -z "$action" ]]; then
                action="$arg"
            else
                extra_args+=("$arg")
            fi
            i=$((i+1))
            ;;
        *)
            extra_args+=("$arg")
            i=$((i+1))
            ;;
    esac
done

# 如果没有指定 action，默认执行 make
if [[ -z "$action" ]]; then
    action="make"
fi

if [[ "$action" == 'make' || "$action" == 'boot' || "$action" == 'make-force' ]]; then
    assign_and_run

    # A5 / A5X = 0x8940 (S5L8940X) / 0x8942 (S5L8942X) / 0x8945 (S5L8945X)
    is_a5=0
    if [[ "$cpid" == "0x8940" || "$cpid" == "0x8942" || "$cpid" == "0x8945" ]]; then
        is_a5=1
    fi

    if [[ "$is_c8a5" == 1 && "$is_a5" == 1 ]]; then
        is_kdfu=0
        # 将 --c8a5 加入待传递参数列表
        extra_args+=("--c8a5")
        log "A5 checkm8 detected, forcing pwnDFU mode (is_kdfu=0)."
    fi
    
    # ===== 构建最终传给 iarch 的参数列表 =====
    exec_args=()
    
    # 1. 如果动作是 boot，把它放在第一个参数
    if [[ "$action" == 'boot' ]]; then
        exec_args+=("boot")
    fi
    
    # 2. 把版本号紧跟在后面（优先用 --version，其次用自动检测的 VERSION）
    if [[ -n "$version" ]]; then
        exec_args+=("$version")
    elif [[ -n "$VERSION" ]]; then
        exec_args+=("$VERSION")
    fi
    
    # 3. 如果是 make-force，自动加上 --force-build
    if [[ "$action" == 'make-force' ]]; then
        exec_args+=("--force")
    fi
    
    # 4. --kdfu 透传规则：
    #    - A5(X) 且未走 --c8a5（is_c8a5=0）：强制加 --kdfu，覆盖 is_kdfu 的显式值
    #    - A5(X) + is_c8a5=1：不加 --kdfu（走 pwnDFU）
    #    - 非 A5(X)：仅当用户显式传了 --kdfu 时加
    if [[ "$iarch" == *"sshrd32.sh"* ]]; then
        if [[ "$is_a5" == 1 && "$is_c8a5" == 0 ]]; then
            exec_args+=("--kdfu")
            log "A5(X) device without checkm8-a5: forcing kDFU"
        elif [[ "$is_kdfu" == 1 ]]; then
            exec_args+=("--kdfu")
        fi
    fi
    
    # 5. 最后附加所有其他透传参数（如 --proxy 等）
    if [[ ${#extra_args[@]} -gt 0 ]]; then
        exec_args+=("${extra_args[@]}")
    fi
        
    # make-force 特有的提示
    if [[ "$action" == 'make-force' ]]; then
        echo "Are you sure you want to recreate ramdisk? Click [Exit Task] if not, waiting 5s"
        sleep 5
    fi

    # 执行
    if [[ ${#exec_args[@]} -gt 0 ]]; then
        exec "$iarch" "${exec_args[@]}"
    else
        exec "$iarch"
    fi

elif [[ "$action" == "dfu" ]]; then
    gotorec
    gotodfu
elif [[ "$action" == 'clear' ]]; then
    rm -rf "$DIR/work" "$DIR/cache" 
elif [[ "$action" == "liter8check" ]]; then
    cpid=$(get_cpid)
    if [[ "$cpid" == '0x8020' ]] || [[ "$cpid" == '0x8030' ]]; then
        PWNED_LITER8=$("$BIN/irecovery" -q 2>/dev/null | grep PWND || true)
        if [[ "$PWNED_LITER8" != *'usbliter8'* ]]; then
            gotorec
            gotodfu
            log "Now unplug your device, plug it onto your development board with usbliter8 firmware flashed"
            sleep 2
            log "Wait for the LED light to show green (If it supports RGB) or shines without blinking (If it doesn't support RGB)"
            sleep 2
            log "Waiting 20s..."
            sleep 20
            log "Checking..."
            PWNED_LITER8=$("$BIN/irecovery" -q 2>/dev/null | grep PWND || true)
        fi
        if [[ "$PWNED_LITER8" == *"usbliter8"* ]]; then
            log "PWND: usbliter8 - pwning success"
        else
            error "Didn't find pwned device, re-pwn and re-click the [Boot Ramdisk] button"
            exit 1
        fi
    else
        :
    fi
elif [[ "$action" == "c8a5check" ]]; then
    if [[ "$is_c8a5" == '1' ]]; then
        PWNED_C8A5=$("$BIN/irecovery" -q 2>/dev/null | grep PWND || true)
        if [[ "$PWNED_C8A5" != *'checkm8'* ]]; then
            gotorec
            gotodfu
            log "Now unplug your device, plug it onto your Arduino with USB host shield"
            sleep 2
            log "Wait for the LED light to blink 3 times, then plug back"
            sleep 2
            log "Waiting 20s..."
            sleep 20
            log "Checking..."
            PWNED_C8A5=$("$BIN/irecovery" -q 2>/dev/null | grep PWND || true)
        fi
        if [[ "$PWNED_C8A5" == *"checkm8"* ]]; then
            log "PWND: checkm8 - pwning success"
        else
            error "Didn't find pwned device, re-pwn and re-click the [Boot Ramdisk] button"
            exit 1
        fi
    else
        :
    fi
elif [[ "$action" == "kdfucheck" ]]; then
    cpid=$(get_cpid)
    iarch=""
    case "$cpid" in
        0x8900|0x8720|0x8920|0x8922|0x8930|0x8940|0x8942|0x8945|0x8947|0x8950|0x8955)
            iarch="$DIR/sshrd32.sh" ;;
    esac
    if [[ "$iarch" == *"sshrd32"* && "$is_c8a5" == '0' ]]; then
        IREC_OUT=$("$BIN"/irecovery -q 2>/dev/null || true)
        srtg=$(echo "$IREC_OUT" | grep '^SRTG:' | cut -d: -f2- | tr -d '[:space:]' || true)
        ecid=$(echo "$IREC_OUT" | grep '^ECID:' | cut -d: -f2- | tr -d '[:space:]' || true)
        if [[ -z "$srtg" && -n "$ecid" ]]; then
            log "No SRTG detected, already pwned iBSS, Successfully entered kDFU mode, continuing..."
        else
            log "Please open [how to use this thing] and read problem 0 in Troubleshooting section, then enter kDFU mode."
            sleep 2
            error "Didn't find kDFU device"
            exit 1
        fi
    fi
elif [[ "$action" == "exitrec" ]]; then
    "$BIN/irecovery" -n
elif [[ "$action" == "erasedfu" ]]; then
    erase_ver="${version:-$VERSION}"
    warn "This utility only supports iOS 9 and above. For iOS 8 and below erasings, please go to ramdisk utilities."
    sleep 1
    warn "This will set an 'oblit-inprogress=5' NVRAM argument to trigger a reset."
    if [[ -z "$erase_ver" ]]; then
        if [[ -n "$VERSION" ]]; then
            erase_ver="$VERSION"
            log "Using auto-detected iOS version: $erase_ver"
        fi
    fi
    if [[ -z "$erase_ver" ]]; then
        error "Cannot detect iOS version (device is not in normal mode), please specify a version (e.g. 9.3.6)"
        exit 1
    fi
    if ! ver_ge "$erase_ver" "9.0"; then
        error "DFU erase via 'oblit-inprogress' is ONLY supported on iOS 9.0 and later."
        error "Your specified version is $erase_ver."
        error "For iOS 8 and below, please use iTunes, Finder, or [Erase Device (iOS 8-)] via Ramdisk."
        exit 1
    fi
    # ===
    gotorec
    gotodfu
    assign_and_run
    if [[ "$cpid" == '0x8020' ]] || [[ "$cpid" == '0x8030' ]]; then
        "$DIR/main" liter8check
    fi
    log "Starting process with version/build: $erase_ver"
    "$iarch" "$erase_ver" --iboot-only && "$iarch" boot --iboot-only
    warn "About to erase device in 10s..."
    sleep 10
    log "Ready to erase..."
    "$BIN"/irecovery -c "setenv oblit-inprogress=5"
    "$BIN"/irecovery -c "saveenv"
    log "Rebooting..."
    "$BIN"/irecovery -c reboot
    log "Erase started, you should see a progress bar on screen...hopefully"
    warn "THERE'S NO TURNING BACK."
elif [[ "$action" == "GiveMeDaEasterEgg676767" ]]; then
    echo "⠀⠀⠀⠀⠀⠀⢀⠀⢀⠆⠀⠀⠀⠀⠀⣀⠔⠊⢁⠠⢀⠂⡁⢂⢐⠠⠈⡄⠅⠌⡀⡂⢂⠂⡂⡐⠠⢂⠐⡐⢠⠂⠄⢡⠨⠐⡐⢐⠐⠨"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⠀⠈⣆⡇⠀⠀⠀⡠⠒⠉⡀⠄⢂⠂⡐⡀⢂⢂⠅⡒⠨⢈⠐⡈⠨⠠⠐⡀⡂⡐⠀⠅⡃⡐⠠⣘⡠⡨⢔⠬⠐⢐⠐⠌⡐"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⠀⠀⠘⠀⠀⢀⠎⠀⡐⢐⠠⠈⠄⢂⢐⠔⠨⠐⢐⠠⠈⢄⣂⢰⢁⠱⢈⠠⠐⡀⢅⠪⠂⠊⠁⠄⠀⠄⡀⠄⡐⡀⢂⠡⠠"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⠀⠀⠀⠀⢠⠂⢀⢊⠨⠀⡂⠡⠨⠂⠄⠡⠈⠌⣀⢦⢳⢱⢪⢪⢆⢪⠢⡘⢔⢈⢠⠀⡂⡁⠅⢂⠡⠁⡂⠡⢀⢂⠐⡐⠐"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⠀⠀⠀⢠⠃⢠⠃⠀⠄⠡⡀⠅⠌⠄⠡⠁⣥⢺⢪⢪⢪⢇⢇⡗⣝⡜⡌⣈⠀⠅⡀⡂⡐⢐⠐⡀⢂⠡⠐⡈⠄⡐⢀⠂⠡"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⠀⠀⢠⠃⢀⠃⠀⡁⠡⢁⠐⠠⠁⠌⡠⡏⡆⡇⡣⡣⢣⢱⠑⠑⠈⠈⠑⠓⡵⡅⠄⢂⠐⡐⢀⠂⡂⠄⠡⠐⡀⢂⠂⠌⡐"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⠀⢀⠂⡀⢆⠠⠐⠠⠁⠂⠨⠐⠁⣔⢣⢣⠪⡊⡎⠜⠈⠀⢀⠐⠈⠀⠐⠀⡈⢆⠕⡀⢂⠐⡐⠐⠠⠨⠠⠁⠔⠠⠈⠄⠂"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⠀⠎⠀⡜⠠⢀⠀⠀⢀⠈⠀⠠⡜⡜⡌⡆⡇⠃⠀⠄⠐⠈⠀⠀⠄⠁⠈⢀⠀⠀⠣⡂⠐⢀⠂⢁⠡⠈⠄⠡⠨⠀⢁⠈⠀"
    sleep 0.25
    echo "⠀⠀⠀⠀⠀⡘⠄⢡⠡⠈⠄⠌⠄⠠⠀⢁⢮⠪⡢⡣⠱⠀⢀⠁⠠⠐⠀⢈⠀⠄⠈⡀⠄⠀⢁⠀⢓⢈⠀⠐⠀⡀⠐⢈⠠⢀⢂⠐⠠⢁"
    sleep 0.25
    echo "⠀⠀⠀⠀⢀⡍⠄⡇⡈⠌⠠⠁⠌⠄⢡⢜⢜⠜⢈⠀⢀⠁⠄⢀⠸⠠⡈⠀⠀⠄⠂⠀⡀⠈⠀⡀⠄⢣⠠⠈⠠⢀⢐⢀⠂⡂⢐⠈⠡⠐"
    sleep 0.25
    echo "⠀⠀⠀⠀⣜⠄⢬⠡⠐⢈⠈⠌⠠⢁⡜⡜⠄⠂⢔⢀⠠⠀⠄⠀⠄⠂⠉⠦⡁⠀⠄⠂⠀⡈⠀⡀⢀⠀⢇⠌⢐⢀⠢⠐⡀⢂⠂⠌⡘⢈"
    sleep 0.25
    echo "⠀⠀⠀⢰⡣⠎⢘⠠⢑⠐⡈⠜⡈⣰⡑⠁⢀⠠⠈⢖⠀⡀⠄⠂⠀⠄⠂⠀⡙⢕⠦⣀⡂⠀⠄⢀⠀⠄⠈⢆⢂⠐⠨⠠⠂⠂⠌⡐⠠⠂"
    sleep 0.25
    echo "⠀⠀⢀⡗⡕⠀⡯⡀⢃⠐⠒⠬⣌⣶⡈⠢⢄⡀⠠⠘⡥⠀⠀⠄⠂⠀⠄⠁⢐⠁⡀⠁⠈⠑⠂⠢⢀⠄⠂⠈⣪⢂⠡⠩⡡⢁⠂⣂⠡⢈"
    sleep 0.25
    echo "⠀⠀⣜⡺⠀⠀⢇⠢⠂⠌⠌⡐⢸⡹⡙⠲⠦⣌⡒⠄⢘⡂⠀⠂⠀⠂⠀⠂⢵⠀⠠⠀⢁⠀⠂⠠⠀⡀⠉⠀⠂⢣⠱⡀⠕⣔⢐⠠⠐⡈"
    sleep 0.25
    echo "⠀⢠⡣⡇⠀⢨⠮⠠⠡⢈⢐⠀⣮⢣⢕⠀⣕⣍⢫⢛⡖⠁⠈⡀⠁⡀⢁⠀⡃⠠⢄⢂⡀⡄⡂⣐⡠⢂⠈⡀⢁⡈⢖⢎⠢⡘⢬⠄⢡⠐"
    sleep 0.25
    echo "⠀⠼⡪⠁⠀⢸⢝⠄⠌⡈⠄⢂⢇⢿⠀⠄⠡⠀⡉⢁⠁⢈⠀⠀⠄⢀⠀⠐⠰⠵⠷⠷⢷⢶⢶⠵⡴⠶⡒⠿⠙⢀⠀⢩⢏⢮⢢⠛⠠⡂"
    sleep 0.25
    echo "⠀⡯⣺⠀⠀⢸⢕⡇⢂⠐⡈⢸⢕⢇⠂⠁⠄⠡⠀⠄⠠⠀⡀⠁⡀⠄⠀⢁⠠⠄⠄⠊⢋⠚⠒⡑⠨⠪⢀⠐⢀⠠⠀⡎⠎⡣⡆⡏⡆⠱"
    sleep 0.25
    echo "⠀⡯⣺⠀⠀⢸⢕⡳⢀⠂⡂⡮⡪⣚⡆⠁⢀⠐⡄⠐⠀⠠⠀⠄⠀⠠⠈⠀⢀⠐⢀⠁⡂⠌⢐⠀⠅⢂⠐⡈⠄⠐⢀⠋⢎⢇⢣⢣⠂⠄"
    sleep 0.25
    echo "⠀⡯⡲⡆⠀⢸⢕⢕⢅⢐⠠⡯⡪⢒⡅⠀⠄⠀⠐⠀⢈⠀⠄⠐⠈⠀⠠⠈⢀⡠⠀⠄⠂⠈⠠⠐⠈⡀⡢⠂⢀⠡⠀⠠⡔⡪⡊⢖⡡⡺"
    sleep 0.25
    echo "⠀⠸⡪⣣⠀⢘⢕⢵⢱⡐⠀⡫⠒⡡⡮⠒⠤⠈⠠⣌⣀⣀⡄⡴⢄⢗⢢⢋⢎⡆⠀⠠⠐⠈⠀⠐⡀⠊⠀⡀⠐⠀⡠⡇⢑⡭⣲⣫⢺⢸"
    sleep 0.25
    echo "⠀⠀⠩⡪⡣⡨⡪⠊⣊⠔⢈⡠⠞⠀⠎⠠⣚⠀⠁⠹⣿⠯⡪⡊⢎⢢⢣⢑⡒⠀⠐⠀⠠⠐⠈⠊⠀⡀⢂⣬⣤⢯⡳⣕⢇⢜⢜⡮⡪⡪"
    sleep 0.25
    echo "⠀⠀⢀⠙⠎⣕⠕⠊⢀⠔⢈⠠⠂⠐⠀⡖⡕⡵⡈⠀⠙⣕⢱⠸⡘⡌⣆⠍⠀⡀⠁⠐⠀⡐⢀⣡⡴⡺⣙⣿⡏⢳⡭⣳⠅⡪⣪⢏⢎⢪"
    sleep 0.25
    echo "⠀⡠⡃⠜⠈⢀⠠⠊⡠⠐⠁⢀⠐⡨⡎⣧⠫⡮⣺⣦⡀⠘⢔⢕⢕⠕⠁⠀⠄⣀⣨⣤⡶⡛⡝⢜⢌⠮⡢⣻⡇⢸⣟⡜⡅⣯⣺⢕⢕⢨"
    sleep 0.25
    echo "⠜⠊⠀⠄⠊⡠⠔⠉⠀⡀⣂⢴⡹⠜⡊⡄⡎⡮⡭⣧⣿⣦⣀⢑⣁⣤⣶⣷⣿⠿⡫⡣⡓⡕⡱⡑⡕⡕⢕⢜⣿⡈⠷⠍⡴⡣⣳⢏⢎⠄"
    sleep 0.25
    echo "⠐⠀⠐⠀⠁⢀⠀⢐⠴⠘⠉⠁⢀⠅⡎⣲⡕⡍⡗⡭⣿⣿⣿⣿⣿⢿⢟⢝⠜⡜⡌⣖⢕⢱⢑⢕⠑⠇⢁⠀⠹⣿⣾⣮⢳⡹⢼⣗⢕⠔"
    sleep 0.25
    echo "⠀⡀⢁⠀⢁⠠⠈⢀⢠⡐⢌⢪⢢⢫⢪⣺⣿⣷⣕⣕⡳⣫⢿⢯⢫⡪⣳⢱⢑⢕⠜⡜⡌⠎⠈⠀⠀⠃⢀⣠⢖⢏⢏⢮⢳⢝⡼⣺⢜⢌"
    sleep 0.25
    echo "⠀⢀⠠⠀⠠⣀⢔⢪⢱⢸⢸⡸⡸⡸⢼⣿⡿⣟⣿⣽⢟⢕⡕⡇⡗⣕⢿⢸⠸⡰⡱⠁⠀⠄⣐⡨⣔⢞⡝⣜⢜⢎⢇⢗⢝⢧⡳⣝⢧⣓"
    exit 0
else
    error "unknown action: $action"
    exit 64
fi