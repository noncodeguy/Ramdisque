#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 1
cd ..

color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

log()    { echo "${color_G}[*] ${*:-}${color_N}"; }
warn()   { echo "${color_Y}[WARNING] ${*:-}${color_N}"; }
error()  { echo "${color_R}[ERROR] ${*:-}${color_N}"; }
input()  { echo "${color_B}${1}${color_N}"; }

contorstop="Continue with an Enter, type anything and press Enter to exit"

installLinux() {
    if [[ $ansins == 5 ]]; then
        log "Finished configuring install command, proceeding..."
    else
        log "This option is for $distro-based distro's users. '$contorstop'"
    fi
    read ans1
    if [[ -z "$ans1" ]]; then
        log "Continue..."
        sudo "$comm" || log "Install Failed, yep, failed."
    else
        log "Exiting..."
        sleep 2
    fi
}

pkgmgrMenu() {
    clear
    input "Select the package mmanager to install the following package:"
    echo " 1) apt    - Debian"
    echo " 2) dnf    - RedHat"
    echo " 3) yum    - RedHat"
    echo " 4) pacamn - Arch"
    echo " 5) configure it myself"
    input "Select a number:"
    read ansins
    if [[ $ansins == 1 ]]; then
        distro="Debian"
        comm="apt install '$pack'"
        installLinux
    elif [[ $ansins == 2 ]]; then
        distro="RedHat"
        comm="dnf install '$pack'"
        installLinux
    elif [[ $ansins == 3 ]]; then
        distro="RedHat"
        comm="yum install '$pack'"
        installLinux
    elif [[ $ansins == 4 ]]; then
        distro="Arch"
        comm="pacman -S '$pack'"
        installLinux
    elif [[ $ansins == 5 ]]; then
        input "Type your install command here, and press Enter:"
        read comm
    fi
}

setVenv() {
    log "Creating venv..."
    python3 -m venv venv
    log "Activating virtual environment..."
    source venv/bin/activate
}

clear
log "This script will guide you through the process of installing several required deps for compiling PyQt6 / Tkinter version of Ramdisque."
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
        sleep 3
        break
    elif [[ $ansvenv == 2 ]]; then
        setvenv=0
        log "Will not set venv and install packs locally"
        sleep 3
        break
    else
        error "Type 1 or 2 plz!"
        sleep 3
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
                log "This will download the installer .pkg from python.org and install it via installer. Sudo is also required."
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
    fi

    log "python3 should be installed from now on."
    sleep 5

    if [[ $ansvenv = 1 ]]; then
        setVenv
    fi

    if [[ -z "$(python3 -m pip list | grep PyQt6)" ||  -z "$(python3 -m pip list | grep PyInstaller)" || -z "$(python3 -m pip list | grep pyte)" || -z "$(python3 -m pip list | grep pexpect)" || -z "$(python3 -m pip list | grep ptyprocess)" || -z "$(python3 -m pip list | grep tkmacosx)" ]]; then
        while true; do
            clear
            input "Select dependencies you want to install:"
            echo " 1) PyQt6 version only"
            echo " 2) Tkinter version only"
            echo " 3) Both"
            input "Type a number here:"
            read anspip
            if [[ "$anspip" == 1 ]]; then
                log "Starting install..."
                python3 -m pip install PyQt6 && log "PyQt6 installed successfully!" && sleep 2
                python3 -m pip install PyInstaller && log "PyInstaller installed successfully!" && sleep 2
                break
            elif [[ "$anspip" == 2 ]]; then
                log "Starting install..."
                python3 -m pip install pyte && log "pyte installed successfully!" && sleep 2
                python3 -m pip install pexpect && log "pexpect installed successfully!" && sleep 2
                python3 -m pip install ptyprocess && log "ptyprocess installed successfully!" && sleep 2
                python3 -m pip install tkmacosx && log log "tkmacosx installed successfully!" && sleep 2
                python3 -m pip install PyInstaller && log "PyInstaller installed successfully!" && sleep 2
                break
            elif [[ "$anspip" == 3 ]]; then
                log "Starting install..."
                python3 -m pip install PyQt6 && log "PyQt6 installed successfully!" && sleep 2
                python3 -m pip install PyInstaller && log "PyInstaller installed successfully!" && sleep 2
                python3 -m pip install pyte && log "pyte installed successfully!" && sleep 2
                python3 -m pip install pexpect && log "pexpect installed successfully!" && sleep 2
                python3 -m pip install ptyprocess && log "ptyprocess installed successfully!" && sleep 2
                python3 -m pip install tkmacosx && log log "tkmacosx installed successfully!" && sleep 2
                break
            else
                error "Please type a number, and press Enter (1, 2, 3 or 4)!"
                sleep 4
            fi
        done
        if [[ -z "$(python3 -m pip list | grep pyimg4)" || "$(python3 -m pip list | grep capstone)" || "$(python3 -m pip list | grep Pillow)" ]]; then
            log "GUI deps are all set, installing usbliter8 ramdisk python deps..."
            if [[ $setvenv == 1 ]]; then
                warn "You can only test usbliter8 ramdisks when venv is loaded!"
                sleep 4
            fi
            python3 -m pip install pyimg4 && log "pyimg4 installed successfully!" && sleep 2
            python3 -m pip install capstone && log "capstone installed successfully!" && sleep 2
            python3 -m pip install Pillow && log "Pillow installed successfully!" && sleep 2
        fi
    else
        log "All python deps are all set!"
    fi
elif [[ "$(uname -s)" == "Linux" ]]; then
    if [[ -z "$(which python3)" ]]; then
        pack="python3"
        while true; do
            pkgmgrMenu
        done
    fi
    log "python3 should be installed from now on."
    sleep 5

    ####### the following pieces should be written on linux. then commit

    if [[ -z "$(python3 -m pip list | grep PyQt6)" ||  -z "$(python3 -m pip list | grep PyInstaller)" || -z "$(python3 -m pip list | grep pyte)" || -z "$(python3 -m pip list | grep pexpect)" || -z "$(python3 -m pip list | grep ptyprocess)" || -z "$(python3 -m pip list | grep tkmacosx)" ]]; then
        input "Do you want to install the required packages via package manager or via pip?"
        echo " 1) pip"
        echo " 2) package manager"
        read anslinux
    fi

    
else
    error "This OS does not support this tool!"
    exit
fi

log "Dependencies should now be configured. You may now start debugging!"