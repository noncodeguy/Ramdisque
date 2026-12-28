# Ramdisque

SSH Ramdisk unified in a graphical user interface form, supports all BootROM-vulnerable devices.

If you encountered any problem(s), please file me an issue on GitHub, it will be solved.

## Supported Platforms

#### Supported Platform: macOS on both Intel & Apple Silicon, and Linux on x86_64 

#### Supported Devices: iPhone 2G - A13 Processors. A12X/Z and A14+ will never be supported until another BootROM PoC releases.

#### Linux does not support usbliter8 (A12/A13) ramdisks (by now). ####

I used Python 3.12 + PyQt6 so it should support 10.13+, at least 10.15+, and modern Linux distros should all work fine

arm64 for Linux is available, but it needs you to compile it after cloning the repo and run distribute.sh.

Windows version is likely IMPOSSIBLE and it will have decent amount of limitations if it’s supported. 

## Features

This tool contains:

Basic Ramdisk creating/booting 

SSH session after booting ramdisk in a new terminal window (only compatible with macOS by now)

DFU erase, Ramdisk erase, TrollStore installation, device data/disk management, file dumping, legacy jailbreak, OTA/Reset disabling...

..and some extra sinister stuffs such as MobileGestalt Bypass, removing Setup.app and disabling thermal monitor. 

## Extensively (not really) tested on...

### Target Devices:

iPod touch 2G (3.1.3/4.2.1)

iPod touch 4 (6.1.6)

iPhone 7 (14.4)

iPhone XR (16.6.1/18.7.10)

iPad 2 (6.1.3/9.3.5)

iPad Air 2 (15.8.4)

iPad 5 (14.4)

iPad Pro 2017 10.5-inch (17.7.11)

### Host

macOS: Monterey 12.5.7/Catalina 10.15.7 hackintosh, SMBIOS Mac mini 2014

Linux: Debian-based distros, Cutefish 1.0 (trixie 13), Ubuntu 26 LTS, Linux Mint Zara (Fedora/Arch not tested!)

### Tested Features

Basic ramdisk creating/booting

SSH (In GUI & manual iproxy + ssh)

Update simulation, DFU erase, ramdisk management...and all other GUI features

Dump SHSH/Activation/SIM/logs, disk data extraction (tested on 32bit devices),

TrollStore installing (2 methods), legacy jailbreaking

## Dependencies

Python 3 is needed for all platforms, download and install Python on macOS for Catalina and above: 

```curl -sLO --progress-bar https://www.python.org/ftp/python/3.15.2/python-3.15.2-macos11.pkg```

To use usbliter8 ramdisks on macOS, please run this command and select "User branch":

```bash -c "$(curl -fsSL https://raw.githubusercontent.com/noncodeguy/Ramdisque/main/devtools/setup.sh)"``` 

## For Users & Devs...

For users, more close-up troubleshooting steps are in MANUAL.md. and for devs, more close-up infos are in devtools/DEVELOPER.md, No explicit information will be written here.

p.s. MANUAL.md is also included in the app by clicking [how to use this], so you don’t need to download one from the repo.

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