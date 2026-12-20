# For Developers

The basis of the application is more than just - /bin, /resources, sshrd32/64/64e.sh, main.sh.

However, I think that making the code structures, usages clear is a important part of my necessity, instead of operating inside the black box, 

### Before Starting...

Sorry for being a lazy mfker, I hardcoded all the directories for macOS/Linux for easy management...annnnnd that's all.

## Structure

This part is written by hand. For tree structures, see below.

### Code
```
/
|__ main.sh (GUI wrapper command entry for ramdisk operations)
|__ sshrd32.sh (32bit ramdisk)
|__ sshrd64.sh (64bit ramdisk)
|__ sshrd64e.sh (A12/A13 ramdisk)
|__ sshcommand.sh (After-SSH command executor)
|__ Ramdisque-Qt5.py (PyQt5-based GUI frontend)
|__ Ramdisque-Tkinter.py (Tkinter-based GUI frontend - deprecated)
|__ compile.sh (Shell script to compile the python script)
|__ update.sh (Update script)
|__ /icons
|   |__ (Icons included in the GUI frontend)
|__ /devtools
|   |__ DEVELOPER.md (Developer manual)
|   |__ compile.sh (Compile windowed apps for Ramdisque)
|   |__ venv.sh (Setup virtual environment for python - optional)
|   |__ setup.sh (Download required packages, )
|__ /bin
|   |__ Darwin (macOS binaries)
|   |__ Linux (Linux binaries)
|__ /resources
|   |__ /16.4 (Pre-made iBoot files)
|   |__ /patch_32 (Diff files to patch firmware components for 32bit ramdisk)
|   |__ /patch_64e (Python scripts to patch firmware components for usbliter8 ramdisk)
|   |__ /shsh (SHSH2 tickets to personalize IM4M signing tickets for checkm8 ramdisks)
|   |__ /sshtars (Tape archives required to be injected inside the ramdisk to provide basic CLI tools, or jailbreaking)
|   |__ sshtarlist.txt
|   |__ IM4M_0x8020 (IM4M ticket for A12)
|   |__ IM4M_0x8030 (IM4M ticket for A13)
|   |__ ivkey (IV/Key for firmware components)
|   |__ firmwares.json
|   |__ com.apple.MobileAssets.plist
|   |__ com.apple.purplebuddy.plist
|   |__ gestaltpatcher (MobileGestalt Bypass patcher binary for iOS 15.0 - 18.2)
|   |__ gestaltpatcher2 (MobileGestalt Bypass patcher binary for iOS 18.2 - 26.2b1)
```

### App - macOS
```
/Contents
|__ Info.plist
|__ /MacOS
|__ /Frameworks
|__ /_CodeSignature
|__ /Resources
|   |__ icons
|__ /Ramdisk
|   |__ main.sh
|   |__ sshrd32.sh
|   |__ sshrd64.sh
|   |__ sshrd64e.sh
|   |__ sshcommand.sh
|   |__ ... (the same as above)
```

### App - Linux (WIP)

The AppImage file is just a empty shell that provides the frontend, all the utilities are saved in ~/ramdisquedata for easy modifying.

psst, you cannot change its name, or move it to any place bc it's hardcoded :| at least now
```
/ramdisquedata
|__ main.sh (GUI wrapper command entry for ramdisk operations)
|__ sshrd32.sh (32bit ramdisk)
|__ sshrd64.sh (64bit ramdisk)
|__ sshrd64e.sh (A12/A13 ramdisk)
|__ sshcommand.sh (After-SSH command executor)
|__ /bin
|   |__ (Linux binaries)
|__ /resources
|   |__ /16.4 (Pre-made iBoot files)
|   |__ /patch_32 (Diff files to patch firmware components for 32bit ramdisk)
|   |__ /patch_64e (Python scripts to patch firmware components for usbliter8 ramdisk)
|   |__ /shsh (SHSH2 tickets to personalize IM4M signing tickets for checkm8 ramdisks)
|   |__ /sshtars (Tape archives required to be injected inside the ramdisk to provide basic CLI tools, or jailbreaking)
|   |__ sshtarlist.txt
|   |__ IM4M_0x8020 (IM4M ticket for A12)
|   |__ IM4M_0x8030 (IM4M ticket for A13)
|   |__ ivkey (IV/Key for firmware components)
|   |__ firmwares.json
|   |__ com.apple.MobileAssets.plist
|   |__ com.apple.purplebuddy.plist
|   |__ gestaltpatcher (MobileGestalt Bypass patcher binary for iOS 15.0 - 18.2)
|   |__ gestaltpatcher2 (MobileGestalt Bypass patcher binary for iOS 18.2 - 26.2b1)
```

## File Tree

### Code
```

```

## Compiling
Simply:

```git clone https://github.com/noncodeguy/Ramdisque && cd Ramdisque && ./devtools/compile.sh```

Make sure you’ve installed PyInstaller via pip to compile.

## Scripts

I've modified the scripts to make them offers a smoother experience on a graphical interface, so the scripts' behaviors changed (A LOT) after my modifications.

Major modifications: Multiple ramdisk caching, ramdisk creation in normal mode, bootchain renamed as [ECID]-[Model]-[Version], and extra arguments.

As for all ramdisk scripts:
```
sshrdXX                    (Create the ramdisk when device is in normal mode)
sshrdXX <version>          (Create the ramdisk when device is in recovery/DFU mode - no version can be detected, must be specified)
sshrdXX boot               (Boot existing ramdisk for target device)
sshrdXX <version> boot     (Boot a ramdisk with version specified - if you created multiple ramdisks/device is in recovery/DFU mode, please specify it)
```

sshrd32 Arguments:
```
--kdfu                     (Boot ramdisk in kDFU mode - default is on for A5(X), skips iBSS sending)
--c8a5                     (Enables checkm8-a5, skips kDFU branch for A5(X) ramdisks)
--force                    (Force remake ramdisk if the current suitable one exists)
--boot                     (Immediately jumps to boot ramdisk process after creating)
--proxy                    (Enable gh-proxy.org GitHub mirror for Chinese users, 更适合中国宝宝体质)
--iboot                    (Only processes iBSS/iBEC, then send them after DFU pwning - serves for DFU erases)
```

sshrd64 Arguments:

```
--force                    (Rebuild even if cached bootchain exists)
--boot                     (Immediately jumps to boot ramdisk process after creating)
--proxy                    (Enable gh-proxy.org GitHub mirror for Chinese users, 更适合中国宝宝体质)
--iboot                    (Only processes iBSS/iBEC, then send them after DFU pwning - serves for DFU erases)
```

sshrd64e Arguments:
```
--url URL                  (Specify direct IPSW URL)
--im4m PATH                (Override IM4M ticket - default is in resources/IM4M_0x80X0)
--kernel stock|patched     (Use stock/patched kernel)
--kpf-set                  (Set KPF to auto or iOS 17 - 27)
--with-fw / --no-fw        (Create ramdisk with USB firmware - idk how this works actually)    
--use-ibss                 (Use iBSS as iBoot component - if the target firmware contains one) 
--dry-run                  (Simulate successful log output)
--sep / --no-sep           (Use/Not use rsepFirmware)
--boot                     (Auto boot after successful build)
--force                    (Rebuild even if cached bootchain exists)
--iboot-only               (Fetch iBoot components (iBSS, iBEC) and send them only, serves for DFU erase) 
--proxy                    (Enable gh-proxy.org GitHub mirror for Chinese users, 更适合中国宝宝体质)
```