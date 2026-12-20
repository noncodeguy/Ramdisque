#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
clear

color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

code() { echo "${color_B}    ${1}${color_N}"; }
log() { echo "${color_G}[*] ${1}${color_N}"; }
warn() { echo "${color_Y}[WARNING] ${1}${color_N}"; }
input() { echo "${color_Y}[Input] ${1}${color_N}"; }
error() { echo "${color_R}[ERROR] ${1}${color_N}"; }

# If there's a new feature update that requires more UI entry, set this to 1 to replace the /A/R.app/C/MacOS/Ramdisque binary
replacebin=0

useproxy() {
    input "Use Github proxy? (Enable this if you're a Chinese user) [y/n]"
    while true; do
        read wow
        if [[ "$wow" == "y" ]]; then
            log "GitHub proxy - gh-proxy.org enabled."
            p="https://gh-proxy.org/raw.githubusercontent.com"
            pl="https://gh-proxy.org/github.com/noncodeguy/Ramdisque/releases/download/latest"
            break
        elif [[ "$wow" == "n" ]]; then
            log "GitHub proxy disabled."
            p="https://raw.githubusercontent.com"
            pl="https://github.com/noncodeguy/Ramdisque/releases/download/latest"
            break
        else
            error "Specify your option with lowercase letter 'y' or 'n'."
        fi
    done
}

updateDarwin() {
    log "Welcome to Ramdisque update script! This script will download and copy the new files into your application."
    sleep 2
    log "Checking updates..."
    if [[ "$(cat /Applications/Ramdisque.app/Contents/Ramdisk/.appconfig/version)" == "1.0" ]]; then
        log "You're using the latest version."
        exit
    fi
    if [[ $replacebin == 1 ]]; then
        log "Please make sure that the application is placed in /Applications and isn't running right now as it would replace the Ramdisque application binary."
        sleep 3
        log "Waiting 10s...If you're still running a task and can't quit, press Ctrl + C"
        sleep 10
        warn "Killing Ramdisque..."
        killall Ramdisque
    fi
    useproxy
    input "Continue with an Enter"
    read -s
    log "Downloading update..."
    curl -sLO --progress-bar "$p/main/update.zip"
    app="/Applications/Ramdisque.app/Contents/Ramdisk"
    log "Removing old files, adding new files..."

    # Add files required to remove here

    # Add files required to add here

    log "Update completed! You may now launch your application to test it out."
}

updateLinux() {
    log "Welcome to Ramdisque update script! This script will download the updated application in /home/whoami/Desktop."
    sleep 2
    log "It's still recommended to download at GitHub website, Continue with an Enter."
    read -s
    useproxy
    input "Continue with an Enter"
    read -s
    log "Downloading update..."
    curl -sLO --progress-bar "$pl/filename" || error "Failed to get the update. Please check your internet connection."
    mv #filename #directory
    log "Update completed! You may now launch your application to test it out."
}

if [[ "$(uname -s)" = "Darwin" ]]; then
    updateDarwin
elif [[ "$(uname -s)" = "Linux" ]]; then
    if [[ "$(uname -m)" = "x86_64" ]]; then
        updateLinux
    else
        error "Sorry bud but your CPU architecture is incompatible!"
    fi
else
    error "Sorry bud but your OS is incompatible!"
fi