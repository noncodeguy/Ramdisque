# Ramdisque

SSH Ramdisk unified in a graphical user interface form, supports all BootROM-vulnerable devices.

If you encountered any problem(s), please file me an issue on GitHub, it will be solved.

## Features

This tool contains:

Basic Ramdisk creating/booting 

SSH session after booting ramdisk in a new terminal window (only compatible with macOS by now)

DFU erase, Ramdisk erase, TrollStore installation, device data/disk management, file dumping, legacy jailbreak, OTA/Reset disabling...

..and some extra sinister stuffs such as MobileGestalt Bypass, removing Setup.app and disabling thermal monitor. 

## Supported Platforms

Supported Platform: macOS, both Intel & Apple Silicon. 

Linux will be supported and distributed as an .AppImage file but NO ETAs, and Windows version is likely IMPOSSIBLE and it will have decent amount of limitations if it’s supported. 

Supported Devices: iPhone 2G - A13 Processors. A12X/Z and A14+ will never be supported until another BootROM PoC releases.

#### Linux does not support usbliter8 ramdisks (by now). ####

On macOS, you have to copy the application to /Applications because I’m a lazy mfker and I hardcoded the directories lol

## Dependencies

Python 3 is needed for all platforms, download and install Python on macOS for Catalina and above: 

```curl -sLO --progress-bar https://www.python.org/ftp/python/3.15.2/python-3.15.2-macos11.pkg```

## For Users & Devs...

For users, more close-up troubleshooting steps are in MANUAL.md. and for devs, more close-up infos are in devtools/DEVELOPER.md, No explicit information will be written here.

p.s. MANUAL.md is also included in the app by clicking [how to use this], so you don’t need to download one from the repo.

## Installing & Uninstalling

On macOS, it's simple as always. mount the .dmg file, drag and drop. To uninstall, simply drag that .app file to the trash can.

On Linux, Only removing the .AppImage is not enough. use this command:

```rm -rf ~/ramdisquedata```

This will remove all dependencies, ramdisks and user configs.

## Special Thanks to…
libimobiledevice — libimobiledevice, libirecovery, iproxy

DeepSeek — dedicated the most script patches and basically 100% frontend code

LukeZGD — basic 32bit ramdisk logic, jailbreak tars, some precomiled binaries

iPh0ne4s/verygenericname — enhanced version of SSHRD_Script

Pa7r0n (Official_I_C_H) — usbliter8 ramdisk (Please support him on Telegram: t.me/Official_I_C_H)

Leeksov — python arm64e patchers

xerub, tihmstar, AldazActivation …. — binaries

matthewgromov199 & enzo_lzrt - the app icon from macosicons.com

hanakim3945 - MobileGestalt bypassing

…and a bunch of people that maybe I didn’t mention. sry