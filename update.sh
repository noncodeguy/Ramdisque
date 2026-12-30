#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
clear

color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

code()   { echo "${color_B}    ${1}${color_N}"; }
log()    { echo "${color_G}[*] ${1}${color_N}"; }
warn()   { echo "${color_Y}[WARNING] ${1}${color_N}"; }
input()  { echo "${color_B}${1}${color_N}"; }
error()  { echo "${color_R}[ERROR] ${1}${color_N}"; }

# If there's a new feature update that requires replacing python binary for macOS, 
# set this to 1 to replace the R.app/C/MacOS/Ramdisque binary
replacebin=1

useproxy() {
    while true; do
        input "Use Github proxy? (Enable this if you're a Chinese user) [y/n]"
        read wow
        if [[ "$wow" == "y" ]]; then
            log "GitHub proxy - gh-proxy.org enabled."
            p="https://gh-proxy.org/raw.githubusercontent.com/noncodeguy/Ramdisque/main/update"
            break
        elif [[ "$wow" == "n" ]]; then
            log "GitHub proxy disabled."
            p="https://raw.githubusercontent.com/noncodeguy/Ramdisque/main/update"
            break
        else
            error "Specify your option with lowercase letter 'y' or 'n'."
        fi
    done
}

updateDarwin() {
    log "Welcome to Ramdisque update script! This script will download and copy the new files into your application."
    sleep 2
    input "Drag and drop your Ramdisque application here:"
    read apphere
    if [[ $replacebin == 1 ]]; then
        log "Please make sure isn't running right now as it would replace the Ramdisque application binary."
        sleep 3
        log "Waiting 10s...If you're still running a task and can't quit, press Ctrl + C"
        sleep 10
        warn "Killing Ramdisque..."
        killall Ramdisque
    fi
    useproxy
    log "Bugfix for this update: Icons paths incorrectly detected"
    log "New features for this update: n/a"
    input "Continue with an Enter"
    read -s
    log "Downloading update..."
    curl -sLO --progress-bar "$p/update-macos.tar"
    log "Removing old files, adding new files..."
    mv update-macos.tar "$apphere/Contents/update-macos.tar"
    tar -xvf "$apphere/Contents/update-macos.tar"
    log "Update completed! You may now launch your application to test it out."
}

updateLinux() {
    log "Welcome to Ramdisque update script! This script will download the updated tape archive."
    input "Drag and drop your folder with Ramdisque & ramdisquedata (not JUST ramdisquedata) here:"
    read folder
    sleep 2
    log "Continue with an Enter."
    read -s
    if [[ $replacebin == 1 ]]; then
        log "Please make sure that the application isn't running right now as it would replace the Ramdisque application binary."
        sleep 3
        log "Waiting 10s...If you're still running a task and can't quit, press Ctrl + C"
        sleep 10
        warn "Killing Ramdisque..."
        killall Ramdisque
        pkill Ramdisque
    fi
    useproxy
    input "Continue with an Enter"
    read -s
    log "Downloading update..."
    if [[ "$(uname -m)" == "arm64" ]]; then
        update="$p/update-arm.tar"
        upfile="update-arm.tar"
    else
        update="$p/update.tar"
        upfile="update.tar"
    fi
    curl -sLO --progress-bar "$update" || error "Failed to get the update. Please check your internet connection."
    mv "$upfile" "$folder/$upfile"
    tar xvf "$upfile"
    log "Update completed! You may now launch your application to test it out."
}

if [[ "$(uname -s)" = "Darwin" ]]; then
    updateDarwin
elif [[ "$(uname -s)" = "Linux" ]]; then
    updateLinux
else
    error "Sorry bud but your OS is incompatible!"
fi