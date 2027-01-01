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

# If there's a new feature update that requires replacing python binary, 
# set this to 1 to replace the binary
replacebin=1

# file name to check if it's updated already
updated=updated1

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

printBugfix() {
    input "2027.1.1"
    input "fix: icon path fix for applications"
    input "hotfix: 32-bit ramdisks unable to boot on A5(X) devices using kDFU"
    input "hotfix: A9(X) and below not disabling lzfse encoding on kernelcache"
    input "hotfix: model - product table mismatched in sshrd64.sh"
    input "hotfix: incorrect ramdisk path on sshrd64"
    input "hotfix: BIN variable unbounded with empty string"
    input "fix: main.sh still goes to DFU tutorial even if user is using an A5(X) device with default kDFU option"
    input "This is a crucial update. Install this update as soon as you can."
}

printFeat() {
    input "nothing (by now)"
}

updateDarwin() {
    log "Welcome to Ramdisque update script! This script will download and replace the new files into your application."
    input "Drag and drop your Ramdisque application here:"
    read apphere
    if [[ -n "$(ls "$apphere/Contents/Ramdisk/.appconfig" | grep "$updated")" ]]; then
        log "Did you just updated?"
        exit
    fi
    if [[ $replacebin == 1 ]]; then
        log "Please make sure isn't running right now as it would replace the Ramdisque application binary."
        sleep 3
        log "Waiting 10s...If you're still running a task and can't quit, press Ctrl + C"
        sleep 10
        warn "Killing Ramdisque..."
        killall Ramdisque
    fi
    log "Bugfixes after 1.0: "
    printBugfix
    log "Feature updates after 1.0: "
    printFeat
    input "Continue with an Enter"
    read -s
    useproxy
    log "Downloading update..."
    curl -LO --progress-bar "$p/update-macos.tar.gz"
    log "Removing old files, adding new files..."
    mv update-macos.tar.gz "$apphere/Contents/update-macos.tar.gz"
    tar -xzvf "$apphere/Contents/update-macos.tar.gz"
    touch "$apphere/Contents/Ramdisk/.appconfig/$updated"
    log "Update completed! You may now launch your application to test it out."
}

updateLinux() {
    if [[ "$(uname -m)" == "arm64" ]]; then
        error "In-GUI update does not support Linux on arm64."
        error "To update, clone the repo and use 'git pull', then run distribute.sh"
        exit
    fi
    log "Welcome to Ramdisque update script! This script will download the updated tape archive."
    input "Drag and drop your folder with Ramdisque & ramdisquedata (not JUST ramdisquedata) here:"
    read folder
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
    log "Bugfixes of this update: "
    printBugfix
    log "New features of this update: "
    printFeat
    input "Continue with an Enter"
    read -s
    useproxy
    log "Downloading update..."
    curl -LO --progress-bar "$p/update-linux.tar.gz" || error "Failed to get the update. Please check your internet connection."
    log "Removing old files, adding new files..."
    mv update-linux.tar.gz "$folder/update-linux.tar.gz"
    tar xzvf "$folder/update-linux.tar.gz"
    rm "$folder/Ramdisque" && mv "$folder/ramdisquedata/Ramdisque" "$folder/Ramdisque"
    touch "$folder/ramdisquedata/.appconfig/$updated"
    log "Update completed! You may now launch your application to test it out."
}

if [[ "$(uname -s)" = "Darwin" ]]; then
    updateDarwin
elif [[ "$(uname -s)" = "Linux" ]]; then
    updateLinux
else
    error "Sorry bud but your OS is incompatible!"
fi