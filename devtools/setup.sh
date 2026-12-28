#!/usr/bin/env bash
set -euo pipefail

color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

log()    { echo "${color_G}[*] ${*:-}${color_N}"; }
warn()   { echo "${color_Y}[WARNING] ${*:-}${color_N}"; }
error()  { echo "${color_R}[ERROR] ${*:-}${color_N}"; }
input()  { echo "${color_B}${1}${color_N}"; }


# Set this to 1 if linux is compatible with usbliter8 ramdisks
usbliter8_for_linux_prepared=0


contorstop="Continue with an Enter, type anything and press Enter to exit"
asset="ipsw_3.1.763_macOS_universal.tar.gz"
asset2="ipsw_3.1.763_Linux_$(uname -m).tar.gz"

useproxy() {
    input "Use Github proxy? (Enable this if you're a Chinese user) [y/n]"
    while true; do
        read wow
        if [[ "$wow" == "y" ]]; then
            log "GitHub proxy - gh-proxy.org enabled."
            url="https://gh-proxy.org/github.com/blacktop/ipsw/releases/download/v3.1.763/$asset" 
            url2="https://gh-proxy.org/github.com/blacktop/ipsw/releases/download/v3.1.763/$asset2"
            break
        elif [[ "$wow" == "n" ]]; then
            log "GitHub proxy disabled."   
            url="https://github.com/blacktop/ipsw/releases/download/v3.1.763/$asset"
            url2="https://github.com/blacktop/ipsw/releases/download/v3.1.763/$asset2"
            break
        else
            error "Specify your option with lowercase letter 'y' or 'n'."
        fi
    done
}

installLinux() {
    if [[ $ansins != 6 ]]; then
        if [[ $ansins == 5 ]]; then
            log "Finished configuring install command, proceeding..."
        else
            log "This option is for $distro-based distro's users. $contorstop"
        fi
        read ans1
        if [[ -z "$ans1" ]]; then
            log "Continue..."
            sudo "$pkgmgr" install "$pack1" "$pack2" || error "Install Failed, yep, failed."
        else
            log "Exiting..."
            sleep 2
        fi
    fi
}

pkgmgrMenu() {
    while true; do
        clear
        input "Select the package manager to install the following package: $pack1 $pack2"
        echo " 1) apt    - Debian"
        echo " 2) dnf    - RedHat"
        echo " 3) yum    - RedHat"
        echo " 4) pacamn - Arch"
        echo " 5) configure it myself"
        echo " 6) your script's miscalculated. skip this step!"
        input "Select a number:"
        read ansins
        if [[ $ansins == 1 ]]; then
            distro="Debian"
            pkgmgr="apt"
            installLinux
            break
        elif [[ $ansins == 2 ]]; then
            distro="RedHat"
            pkgmgr="dnf"
            installLinux
            break
        elif [[ $ansins == 3 ]]; then
            distro="RedHat"
            pkgmgr="yum"
            installLinux
            break
        elif [[ $ansins == 4 ]]; then
            distro="Arch"
            pkgmgr="pacman"
            installLinux
            break
        elif [[ $ansins == 5 ]]; then
            input "Type your package manager command here (e.g. flatpak), and press Enter:"
            read pkgmgr
            installLinux
            break
        elif [[ $ansins == 6 ]]; then
            log "Skipping..."
            sleep 1
            break
        else
            error "1, 2, 3, 4, 5 or 6 plz!"
            sleep 1
        fi
    done
}

setVenv() {
    log "Creating venv..."
    python3 -m venv venv
    log "Activating virtual environment..."
    source venv/bin/activate
}

while true; do
    clear
    log "If you want to install deps for usbliter8 ramdisk, switch to User branch to install;"
    log "If you want to compile the application, switch to Developer branch to install."
    input "Please make a selection (1/2):"
    echo " 1) User branch"
    echo " 2) Developer branch"
    read ansbrch
    if [[ $ansbrch == 1 ]]; then
        log "Switching to User branch"
        sleep 1
        imuser=1
        break
    elif [[ $ansbrch == 2 ]]; then
        log "Switching to Developer branch"
        sleep 1
        imuser=0
        break
    else
        error "1 or 2 plz!"
        sleep 2
    fi
done

if [[ $imuser == 1 ]]; then
    if [[ $usbliter8_for_linux_prepared == 1 || "$(uname -s)" == "Darwin" ]]; then
        clear
        log "This script will guide you through the process of installing several deps in order to run usbliter8 ramdisk."
        log "About to install:"
        echo "python3"
        echo "pyimg4 (via pip)"
        echo "capstone (via pip)" 
        echo "Pillow (via pip)"
        echo "ipsw (on github)"
        log "pip is bundled with python3."
        input "Continue with an Enter."
        read -s
        log "Checking python3..."
        if [[ -z "$(which python3)" ]]; then
            if [[ "$(uname -s)" == "Darwin" ]]; then
                while true; do
                    clear
                    log "No python3 detected. Install it via Homebrew, MacPorts or .pkg installer?"
                    log "To compile universal2 apps, please use selection 3!"
                    echo " 1) -> Homebrew (brew install python3)"
                    echo " 2) -> MacPorts (sudo port install python3)"
                    echo " 3) -> .pkg Installer (curl url && installer)"
                    echo " 4) -> About..."
                    input "Select your option:"
                    read ans
                    if [[ $ans == 1 ]]; then
                        if [[ "$(uname -m)" != "arm64" ]]; then
                            log "Homebrew will grab all source code and compile it from zero, so installing via Homebrew is deprecated on Intel Macs."
                            log "$contorstop"
                            read ans1
                            if [[ -z $ans1 ]]; then
                                log "Beginning install..."
                                brew install python3 && break
                            else
                                log "Alright then...exit."
                            fi
                        fi
                    elif [[ $ans == 2 ]]; then
                        log "You need to grant root access to install it via MacPorts...it won't hurt anything, anyways."
                        log "$contorstop"
                        read ans2
                        if [[ -z "$ans2" ]]; then
                            log "Beginning install..."
                            sudo port install python3 && break 
                        else
                            log "Alright then...exit"
                        fi
                    elif [[ $ans == 3 ]]; then
                        log "This will download the installer .pkg from python.org and install it via installer. sudo is also required."
                        log "If you wanna compile a universal2 application, this is your choice."
                        log "$contorstop"
                        read ans3
                        if [[ -z "$ans3" ]]; then
                            log "Beginning download..."
                            curl -LO --progress-bar https://www.python.org/ftp/python/3.15.2/python-3.15.2-macos11.pkg
                            log "Beginning install..."
                            installer -allowUntrusted -verbose -pkg ./python-3.15.2-macos11.pkg -target /
                        else 
                            log "Alright then...exit"
                        fi
                    elif [[ $ans == 4 ]]; then
                        log "Option 1 is recommended for A-Silicon Macs because it will NOT download standalone binary(-y+ies) on Intel Macs."
                        log "Option 2 is recommended for Intel Macs, the reason is above. Also you'll need to provide root access."
                        log "Option 3 is the most recommended one because the binaries from .pkg installer is compatible with all archs, root access also."
                        log "Option 4...you knew what it is."
                        log "Press Enter to return to install menu"
                        read -s
                    else
                        log "1, 2, 3, 4 plz!"
                        sleep 3
                    fi
                done
            elif [[ "$(uname -s)" == "Linux" ]]; then
                pack1="python3"
                pack2=""
                pkgmgrMenu
            fi
        else
            :
        fi
        log "python3 should be installed."
        sleep 2

        if [[ -z "$(python3 -m pip list | grep pyimg4)" || -z "$(python3 -m pip list | grep capstone)" || -z "$(python3 -m pip list | grep Pillow)" ]]; then
            log "Installing usbliter8 ramdisk python deps..."
            if [[ "$(uname -s)" == "Linux" ]]; then
                log "Using Linux, applying --break-system-packages arg. This wom't hurt anything."
                sleep 1
                bsp="--break-system-packages"
            else
                bsp=""
            fi
            python3 -m pip install pyimg4 ${bsp:+"$bsp"} && log "pyimg4 installed successfully!" && sleep 2
            python3 -m pip install capstone ${bsp:+"$bsp"} && log "capstone installed successfully!" && sleep 2
            python3 -m pip install Pillow ${bsp:+"$bsp"} && log "Pillow installed successfully!" && sleep 2
        else
            :
        fi

        log "All python deps are all set!"
        sleep 1

    
        if [[ ! -z "$(which ipsw)" ]]; then
            while true; do
                clear
                input "Install blacktop - ipsw on which directory? (1/2/3)"
                echo " 1) /usr/local/bin"
                echo " 2) /usr/bin"
                input "Sudo is required."
                input "Enter a number (1/2/3):"
                read ipsw
                if [[ $ipsw == 1 ]]; then
                    log "Will install it to /usr/local/bin"
                    dest="/usr/local/bin"
                    sleep 1
                    break
                elif [[ $ipsw == 2 ]]; then
                    log "Will install it to /usr/bin"
                    dest="/usr/bin"
                    sleep 1
                    break
                else
                    error "1, 2 or 3 plz!"
                    sleep 2
                fi
            done
            useproxy
            log "Getting ipsw..."
            curl -LO --progress-bar "$url"
            log "Decompressing..."
            tar xzvf "$asset"
            log "Installing..."
            if [[ $ipsw == 1 || $ipsw == 2 ]]; then
                sleep 1
                log "Please type your sudo password."
                sudo mv ipsw "$dest/ipsw"
            fi
        fi
        if [[ -z "$(which ipsw)" ]]; then
            error "Install failed. You might gonna move the ipsw binary to destination path by hand."
        fi
        log "All deps are installed!"
    else
        error "usbliter8 ramdisks are not supported on Linux (by now)."
    fi

elif [[ $imuser == 0 ]]; then
    cd "$(dirname "$0")"
    DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    cd "$DIR" || exit 1
    cd ..
    clear
    log "This script will guide you through the process of installing several required deps for compiling PyQt6 / Tkinter version of Ramdisque."
    if [[ "$(uname -s)" == "Linux" ]]; then
        warn "Linux does NOT support compiling tkinter version, as it requires tkmacosx pip module, but it's only supported on macOS!"
    fi
    log "About to install::"
    echo "python3"
    echo "pyimg4 (pip)"
    echo "capstone (pip)"
    echo "Pillow (pip)"
    if [[ "$(uname -s)" == "Linux" ]]; then
        echo "PyQt6 (pip/package manager)"
        echo "PyInstaller (pip/package manager)"
    elif [[ "$(uname -s)" == "Darwin" ]]; then
        echo "PyQt6 (pip)"
        echo "PyInstaller (pip)"
        echo "pyte (pip, optional)"
        echo "pexpect (pip, optional)"
        echo "ptyprocess (pip ,optional)"
        echo "tkmacosx (pip, optional)"
    fi
    echo "ipsw (on GitHub)"
    log "pip is bundled with python3."
    input "Continue with an Enter, Ctrl + C to exit"
    read -s

    while true; do
        clear
        input "Set up virtual environment (venv) or install the packages locally?"
        echo " 1) venv"
        echo " 2) local"
        input "Make a selection:"
        read ansvenv
        if [[ $ansvenv == 1 ]]; then
            setvenv=1
            log "Will set up venv before installing python deps."
            sleep 1
            break
        elif [[ $ansvenv == 2 ]]; then
            setvenv=0
            log "Will not set up venv and install packs locally."
            sleep 1
            break
        else
            error "Type 1 or 2 plz!"
            sleep 2
        fi
    done

    if [[ "$(uname -s)" == "Darwin" ]]; then
        if [[ -z "$(which python3)" ]]; then
            while true; do
                clear
                log "No python3 detected. Install it via Homebrew, MacPorts or .pkg installer?"
                log "To compile universal2 apps, please use selection 3!"
                echo " 1) -> Homebrew (brew install python3)"
                echo " 2) -> MacPorts (sudo port install python3)"
                echo " 3) -> .pkg Installer (curl url && installer)"
                echo " 4) -> About..."
                input "Select your option:"
                read ans
                if [[ $ans == 1 ]]; then
                    if [[ "$(uname -m)" != "arm64" ]]; then
                        log "Homebrew will grab all source code and compile it from zero, so installing via Homebrew is deprecated on Intel Macs."
                        log "$contorstop"
                        read ans1
                        if [[ -z $ans1 ]]; then
                            log "Beginning install..."
                            brew install python3 && break
                        else
                            log "Alright then...exit."
                        fi
                    fi
                elif [[ $ans == 2 ]]; then
                    log "You need to grant root access to install it via MacPorts...it won't hurt anything, anyways."
                    log "$contorstop"
                    read ans2
                    if [[ -z "$ans2" ]]; then
                        log "Beginning install..."
                        sudo port install python3 && break 
                    else
                        log "Alright then...exit"
                    fi
                elif [[ $ans == 3 ]]; then
                    log "This will download the installer .pkg from python.org and install it via installer. sudo is also required."
                    log "If you wanna compile a universal2 application, this is your choice."
                    log "$contorstop"
                    read ans3
                    if [[ -z "$ans3" ]]; then
                        log "Beginning download..."
                        curl -LO --progress-bar https://www.python.org/ftp/python/3.15.2/python-3.15.2-macos11.pkg
                        log "Beginning install..."
                        installer -allowUntrusted -verbose -pkg ./python-3.15.2-macos11.pkg -target /
                    else 
                        log "Alright then...exit"
                    fi
                elif [[ $ans == 4 ]]; then
                    log "Option 1 is recommended for A-Silicon Macs because it will NOT download standalone binary(-y+ies) on Intel Macs."
                    log "Option 2 is recommended for Intel Macs, the reason is above. Also you'll need to provide root access."
                    log "Option 3 is the most recommended one because the binaries from .pkg installer is compatible with all archs, root access also."
                    log "Option 4...you knew what it is."
                    log "Press Enter to return to install menu"
                    read -s
                else
                    log "1, 2, 3, 4 plz!"
                    sleep 2
                fi
            done
        fi

        log "python3 should be installed."
        sleep 2

        if [[ $ansvenv = 1 ]]; then
            setVenv
        fi

        while true; do
            clear
            input "Select dependencies you want to install:"
            echo " 1) PyQt6 version only"
            echo " 2) Tkinter version only"
            echo " 3) Both"
            input "Type a number here:"
            read anspip
            if [[ "$anspip" == 1 ]]; then
                log "Checking install status..."
                sleep 1
                if [[ -z "$(python3 -m pip list | grep PyQt6)" || -z "$(python3 -m pip list | grep pyinstaller)" ]]; then
                    log "Starting install..."
                    python3 -m pip install PyQt6 && log "PyQt6 installed successfully!" && sleep 2
                    python3 -m pip install PyInstaller && log "PyInstaller installed successfully!" && sleep 2
                fi
                
                break
            elif [[ "$anspip" == 2 ]]; then
                log "Checking install status..."
                sleep 1
                if [[ -z "$(python3 -m pip list | grep pyte)" || -z "$(python3 -m pip list | grep pexpect)" || -z "$(python3 -m pip list | grep ptyprocess)" || -z "$(python3 -m pip list | grep tkmacosx)" ]]; then
                    log "Starting install..."
                    python3 -m pip install pyte && log "pyte installed successfully!" && sleep 2
                    python3 -m pip install pexpect && log "pexpect installed successfully!" && sleep 2
                    python3 -m pip install ptyprocess && log "ptyprocess installed successfully!" && sleep 2
                    python3 -m pip install tkmacosx && log log "tkmacosx installed successfully!" && sleep 2
                    python3 -m pip install PyInstaller && log "PyInstaller installed successfully!" && sleep 2
                fi
                log "Install succeeded!"
                break
            elif [[ "$anspip" == 3 ]]; then
                log "Checking install status..."
                sleep 1
                if [[ -z "$(python3 -m pip list | grep PyQt6)" || -z "$(python3 -m pip list | grep pyinstaller)" || -z "$(python3 -m pip list | grep pyte)" || -z "$(python3 -m pip list | grep pexpect)" || -z "$(python3 -m pip list | grep ptyprocess)" || -z "$(python3 -m pip list | grep tkmacosx)" ]]; then
                    log "Starting install..."
                    python3 -m pip install PyQt6 && log "PyQt6 installed successfully!" && sleep 2
                    python3 -m pip install PyInstaller && log "PyInstaller installed successfully!" && sleep 2
                    python3 -m pip install pyte && log "pyte installed successfully!" && sleep 2
                    python3 -m pip install pexpect && log "pexpect installed successfully!" && sleep 2
                    python3 -m pip install ptyprocess && log "ptyprocess installed successfully!" && sleep 2
                    python3 -m pip install tkmacosx && log log "tkmacosx installed successfully!" && sleep 2
                fi
                log "Install succeeded!"
                break
            else
                error "Please type a number, and press Enter (1, 2, 3 or 4)!"
                sleep 2
            fi
        done
        if [[ -z "$(python3 -m pip list | grep pyimg4)" || -z "$(python3 -m pip list | grep capstone)" || -z "$(python3 -m pip list | grep Pillow)" ]]; then
            log "GUI deps are all set, installing usbliter8 ramdisk python deps..."
            if [[ $setvenv == 1 ]]; then
                warn "You can only test usbliter8 ramdisks when venv is loaded!"
                sleep 3
            fi
            python3 -m pip install pyimg4 && log "pyimg4 installed successfully!" && sleep 2
            python3 -m pip install capstone && log "capstone installed successfully!" && sleep 2
            python3 -m pip install Pillow && log "Pillow installed successfully!" && sleep 2
        fi
        if [[ -z "$(python3 -m pip list | grep dmgbuild)" ]]; then
            while true; do
                clear
                input "Do you want to install dmgbuild via pip to create distribution packages? (1 for yes, 0 for no)"
                read dbuild
                if [[ $dbuild == 1 ]]; then
                    log "Will install dmgbuild for building dmg installers."
                    swver="$(sw_vers -productVersion)"
                    getver="$(echo "$swver" | cut -d. -f1)"
                    if [[ $getver -le 12 ]]; then
                        log "Detected software platform on $swver, cannot use dmgbuild 2.0+ because it's using 'diskutil image' subcommand instead of 'hdiutil', which is unsupported on Monterey, installing 1.6.7..."
                        sleep 3
                        python3 -m pip install "dmgbuild==1.6.7" && log "Install completed!"
                    else
                        python3 -m pip install dmgbuild && log "Install completed!"
                    fi
                    break
                elif [[ $dbuild == 2 ]]; then
                    log "Will not install dmgbuild via pip."
                    break
                else
                    error "1 or 2 plz!"
                    sleep 2
                fi
            done
        fi

        log "All python deps are all set!"
        sleep 1
        if [[ ! -z "$(which ipsw)" || ! -z "$(pwd)/bin/Darwin/ipsw" ]]; then
            while true; do
                clear
                input "Install blacktop - ipsw on which directory? (1/2/3)"
                echo " 1) /usr/local/bin"
                echo " 2) /usr/bin"
                echo " 3) $(pwd)/bin/Darwin"
                log "For devs don't really use (or don't even know what is) it, please select option 3."
                log "Option 1/2 requires sudo."
                input "Enter a number (1/2/3):"
                read ipswmac
                if [[ $ipswmac == 1 ]]; then
                    log "Will install it to /usr/local/bin"
                    dest="/usr/local/bin"
                    sleep 1
                    break
                elif [[ $ipswmac == 2 ]]; then
                    log "Will install it to /usr/bin"
                    dest="/usr/bin"
                    sleep 1
                    break
                elif [[ $ipswmac == 3 ]]; then
                    log "Will install to $(pwd)/bin/Darwin"
                    sleep 1
                    break
                else
                    error "1, 2 or 3 plz!"
                    sleep 2
                fi
            done
            useproxy
            log "Getting ipsw..."
            curl -LO --progress-bar "$url"
            log "Decompressing..."
            tar xzvf "$asset"
            log "Installing..."
            if [[ $ipswmac == 1 || $ipswmac == 2 ]]; then
                sleep 1
                log "You selected /usr(/local)/bin. sudo is required."
                sudo mv ipsw "$dest/ipsw"
            elif [[ $ipswmac == 3 ]]; then
                mv ipsw ./bin/Darwin/ipsw
            fi
            if [[ -z "$(which ipsw)" && -z "$(pwd)/bin/Darwin/ipsw" ]]; then
                error "Install failed. You might gonna move the ipsw binary to destination path by hand."
            fi
            log "Cleaning up..."
            rm -rf manpages completions LICENSE config.example.yml "$asset"
        fi
        log "Dependencies should now be configured. You may now start debugging!"
    elif [[ "$(uname -s)" == "Linux" ]]; then
        if [[ -z "$(which python3)" ]]; then
            pack1="python3"
            pack2=""
            pkgmgrMenu
        fi
        log "python3 should be installed."
        sleep 2
        if [[ -z "$(python3 -m pip list | grep PyQt6)" || -z "$(python3 -m pip list | grep pyinstaller)" ]]; then
            while true; do
                clear
                input "Do you want to install the required packages via package manager or via pip?"
                echo " 1) pip (with --break-system-packages arg)"
                echo " 2) package manager"
                read anslinux
                if [[ $anslinux == 1 ]]; then
                    log "Install deps via pip with --break-system-packages. This won't hurt anything."
                    sleep 1
                    break
                elif [[ $anslinux == 2 ]]; then
                    log "Install deps via package manager."
                    sleep 1
                    break
                else
                    error "1 or 2 plz!"
                    sleep 2
                fi
            done
        fi
        if [[ $anslinux == 1 ]]; then
            python3 -m pip install PyQt6 --break-system-packages && log "PyQt6 installed successfully!"
            python3 -m pip install PyInstaller --break-system-packages && log "PyInstaller installed successfully!"
        elif [[ $anslinux == 2 ]]; then
            pack1="python3-pyqt6"
            pack2="python3-pyinstaller"
            pkgmgrMenu
        fi

        if [[ $usbliter8_for_linux_prepared == 1 || -z "$(python3 -m pip list | grep pyimg4)" || "$(python3 -m pip list | grep capstone)" || "$(python3 -m pip list | grep Pillow)" ]]; then
            log "GUI deps are all set, installing usbliter8 ramdisk python deps..."
            warn "Package managers on Linux distros (at least apt) does not support installation for pyimg4/Pillow. Will install via pip with --break-system-packages arg..."
            sleep 3
            if [[ $setvenv == 1 ]]; then
                warn "You can only test usbliter8 ramdisks when venv is loaded!"
                sleep 3
            fi
            python3 -m pip install pyimg4 --break-system-packages && log "pyimg4 installed successfully!" && sleep 2
            python3 -m pip install capstone --break-system-packages && log "capstone installed successfully!" && sleep 2
            python3 -m pip install Pillow -- break-system-packages && log "Pillow installed successfully!" && sleep 2
        fi

        log "All python deps are all set!"
        if [[ -z "$(which ipsw)" || -z "$(pwd)/bin/Linux/$(uname -m)/ipsw" ]]; then
            while true; do
                clear
                input "Install blacktop - ipsw on which directory? (1/2/3)"
                echo " 1) /usr/local/bin"
                echo " 2) /usr/bin"
                echo " 3) $(pwd)/bin/Linux/$(uname -m)"
                log "For devs don't really use (or don't even know what is) it, please select option 3."
                log "Option 1/2 requires sudo."
                input "Enter a number (1/2/3):"
                read ipswlinux
                if [[ $ipswlinux == 1 ]]; then
                    log "Will install it to /usr/local/bin"
                    dest="/usr/local/bin"
                    sleep 1
                    break
                elif [[ $ipswlinux == 2 ]]; then
                    log "Will install it to /usr/bin"
                    dest="/usr/bin"
                    sleep 1
                    break
                elif [[ $ipswlinux == 3 ]]; then
                    log "Will install to $(pwd)/bin/Linux/your_arch"
                    sleep 1
                    break
                else
                    error "1, 2 or 3 plz!"
                    sleep 2
                fi
            done
        fi
        useproxy
        log "Getting ipsw..."
        curl -LO --progress-bar "$url2"
        log "Unzipping..."
        tar xvzf "$asset2"
        log "Installing..."
        if [[ $ipswlinux == 1 || $ipswlinux == 2 ]]; then
            sleep 1
            log "You selected /usr(/local)/bin. sudo is required."
            sudo mv ipsw "$dest/ipsw"
        elif [[ $ipswlinux == 3 ]]; then
            if [[ "$(uname -m)" == "x84_64" ]]; then
                mv ipsw ./bin/Linux/x86_64/ipsw
            elif [[ "$(uname -m)" == "arm64" ]]; then
                mv ipsw ./bin/Linux/arm64/ipsw
            fi
        fi
        if [[ -z "$(which ipsw)" && -z "$(pwd)/bin/Linux/$(uname -m)/ipsw" ]]; then
            error "Install failed. You might gonna move the ipsw binary to destination path by hand."
        fi
        log "Cleaning up..."
        rm -rf manpages completions LICENSE config.example.yml "$asset2"
        log "Dependencies should now be configured. You may now start debugging!"
    else
        error "This OS does not support this tool!"
        exit
    fi
fi