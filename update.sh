set -euo pipefail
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

log "Welcome to Ramdisque update script! This script will download and copy the new files into your application."
sleep 2
log "Please make sure that the application is placed in /Applications and isn't running right now as it would replace the Ramdisque application binary."
input "Use Github proxy? (Enable this if you're a Chinese user) [y/n]"
read -s wow
if [[ "$wow" == "y" ]]; then
    log "GitHub proxy - gh-proxy.org enabled."
    p="https://gh-proxy.org/raw.githubusercontent.com"
else
    log "GitHub proxy disabled."
    p="https://raw.githubusercontent.com"
fi

input "Continue with an Enter"
read -s
log "Downloading scripts..."
curl -sLO --progress-bar "$p/main/update.zip"
app="/Applications/Ramdisque.app/Contents/Ramdisk"
log "Removing old files, adding new files..."

# Add files required to remove here

# Add files required to add here

log "Update completed! You may now launch your application to test it out."