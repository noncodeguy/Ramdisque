# For Developers

The basis of the application is more than just - /bin, /resources, sshrd32/64/64e.sh, main.sh.

However, I think that making the code structures, usages clear is a important part of my necessity, instead of operating inside the black box, 

## Structure

In python code, set isInDevelopment mode to 1 to test the scripts. This option will change behaviors on how the python scripts recognizes the filetree, more infos are in the python script.

This part is written by hand. For tree structures, see below.

### Code
```
/
|__ main.sh (GUI wrapper command entry for ramdisk operations)
|__ sshrd32.sh (32bit ramdisk)
|__ sshrd64.sh (64bit ramdisk)
|__ sshrd64e.sh (A12/A13 ramdisk)
|__ sshcommand.sh (After-SSH command executor)
|__ Ramdisque-Qt6.py (PyQt6-based GUI frontend)
|__ Ramdisque-Tkinter.py (Tkinter-based GUI frontend - deprecated)
|__ update.sh (Update script)
|__ /icons
|   |__ (Icons included in the GUI frontend)
|__ /devtools
|   |__ DEVELOPER.md (Developer manual)
|   |__ distribute.sh (Compile windowed apps for Ramdisque)
|   |__ dmgsetting.py (dmg settings for dmgbuild to pack .dmg file on macOS)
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

### App - Linux

The binary is just a empty shell (not Shell) that provides the frontend, all the utilities are saved in ./ramdisquedata/Ramdisque for easy modifying.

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
/Ramdisque
├── MANUAL.md
├── README.md
├── Ramdisque-Qt6.py
├── Ramdisque-Tkinter.py
├── bin
│   ├── KPlooshFinder
│   ├── Kernel64Patcher
│   ├── apfs-tool
│   ├── gaster
│   ├── gtar
│   ├── hfsplus
│   ├── iBoot32Patcher
│   ├── iBoot64Patcher
│   ├── iPwnder32
│   ├── ibootim
│   ├── ideviceenterrecovery
│   ├── ideviceinfo
│   ├── img3maker
│   ├── img4
│   ├── img4tool
│   ├── iproxy
│   ├── ipwnder
│   ├── irecovery
│   ├── jq
│   ├── kairos
│   ├── kerneldiff
│   ├── lib
│   │   ├── libideviceactivation-1.0.2.dylib
│   │   ├── libimobiledevice-1.0.6.dylib
│   │   ├── libimobiledevice-glue-1.0.0.dylib
│   │   ├── libirecovery-1.0.5.dylib
│   │   ├── libplist-2.0.12.dylib
│   │   ├── libplist-2.0.4.dylib
│   │   ├── libtatsu.0.dylib
│   │   ├── libusb-1.0.0.dylib
│   │   ├── libusbmuxd-2.0.6.dylib
│   │   └── libusbmuxd-2.0.7.dylib
│   ├── litera1n
│   ├── primepwn
│   ├── pzb
│   ├── sshpass
│   ├── trustcache
│   ├── usbliter8_boot
│   └── xpwntool
├── devtools
│   ├── DEVELOPER.md
│   ├── distribute.sh
│   └── setup.sh
├── icons
│   ├── 1.png
│   ├── 2.png
│   ├── 3.png
│   ├── 4.png
│   ├── 5.png
│   ├── 6.png
│   └── icon-windowed.icns
├── main.sh
├── resources
│   ├── 16.4
│   │   ├── j127ap_16.4_iBEC.img4
│   │   ├── j127ap_16.4_iBSS.img4
│   │   ├── j128ap_16.4_iBEC.img4
│   │   ├── j128ap_16.4_iBSS.img4
│   │   ├── j71sap_16.4_iBEC.img4
│   │   ├── j71sap_16.4_iBSS.img4
│   │   ├── j71tap_16.4_iBEC.img4
│   │   ├── j71tap_16.4_iBSS.img4
│   │   ├── j72sap_16.4_iBEC.img4
│   │   ├── j72sap_16.4_iBSS.img4
│   │   ├── j72tap_16.4_iBEC.img4
│   │   ├── j72tap_16.4_iBSS.img4
│   │   ├── j98aap_16.4_iBEC.img4
│   │   ├── j98aap_16.4_iBSS.img4
│   │   ├── j99aap_16.4_iBEC.img4
│   │   └── j99aap_16.4_iBSS.img4
│   ├── com.apple.MobileAsset.plist
│   ├── com.apple.purplebuddy.plist
│   ├── firmwares.json
│   ├── hacktivate
│   │   ├── RaptorActivation.pem
│   │   ├── gestaltpatcher
│   │   └── gestaltpatcher2
│   ├── im4m
│   │   ├── IM4M_0x7000
│   │   ├── IM4M_0x8000
│   │   ├── IM4M_0x8010
│   │   ├── IM4M_0x8015
│   │   ├── IM4M_0x8020
│   │   ├── IM4M_0x8030
│   │   └── IM4M_0x8960
│   ├── ivkey
│   ├── patch_32
│   │   ├── Down_iPhone1,1_3.1.2_7D11.bundle
│   │   │   ├── LLB.m68ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.m68ap.RELEASE.patch
│   │   │   ├── iBoot.m68ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── lockdownd.patch
│   │   ├── Down_iPhone1,1_3.1.3_7E18.bundle
│   │   │   ├── LLB.m68ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.m68ap.RELEASE.patch
│   │   │   ├── iBoot.m68ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── lockdownd.patch
│   │   ├── Down_iPhone1,1_3.1_7C144.bundle
│   │   │   ├── LLB.m68ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.m68ap.RELEASE.patch
│   │   │   ├── iBoot.m68ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── lockdownd.patch
│   │   ├── Down_iPhone1,2_3.1.2_7D11.bundle
│   │   │   ├── LLB.n82ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n82ap.RELEASE.patch
│   │   │   ├── iBoot.n82ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── lockdownd.patch
│   │   ├── Down_iPhone1,2_3.1.3_7E18.bundle
│   │   │   ├── LLB.n82ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n82ap.RELEASE.patch
│   │   │   ├── iBoot.n82ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── lockdownd.patch
│   │   ├── Down_iPhone1,2_3.1_7C144.bundle
│   │   │   ├── LLB.n82ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n82ap.RELEASE.patch
│   │   │   ├── iBoot.n82ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── lockdownd.patch
│   │   ├── Down_iPhone1,2_4.1_8B117.bundle
│   │   │   ├── 018-7079-079.patch
│   │   │   ├── LLB.n82ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBEC.n82ap.RELEASE.patch
│   │   │   ├── iBSS.n82ap.RELEASE.patch
│   │   │   ├── iBoot.n82ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   ├── lockdownd.patch
│   │   │   └── restoredexternal.patch
│   │   ├── Down_iPhone1,2_4.2.1_8C148.bundle
│   │   │   ├── 038-0029-002.patch
│   │   │   ├── LLB.n82ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBEC.n82ap.RELEASE.patch
│   │   │   ├── iBSS.n82ap.RELEASE.patch
│   │   │   ├── iBoot.n82ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── lockdownd.patch
│   │   ├── Down_iPod1,1_3.1.1_7C145.bundle
│   │   │   ├── LLB.n45ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n45ap.RELEASE.patch
│   │   │   ├── iBoot.n45ap.RELEASE.patch
│   │   │   └── kernelcache.release.patch
│   │   ├── Down_iPod1,1_3.1.2_7D11.bundle
│   │   │   ├── LLB.n45ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n45ap.RELEASE.patch
│   │   │   ├── iBoot.n45ap.RELEASE.patch
│   │   │   └── kernelcache.release.patch
│   │   ├── Down_iPod1,1_3.1.3_7E18.bundle
│   │   │   ├── LLB.n45ap.RELEASE.patch
│   │   │   ├── WTF.s5l8900xall.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n45ap.RELEASE.patch
│   │   │   ├── iBoot.n45ap.RELEASE.patch
│   │   │   └── kernelcache.release.patch
│   │   ├── Down_iPod2,1_3.1.1_7C145.bundle
│   │   │   ├── LLB.n72ap.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n72ap.RELEASE.patch
│   │   │   ├── iBoot.n72ap.RELEASE.patch
│   │   │   └── kernelcache.release.patch
│   │   ├── Down_iPod2,1_3.1.2_7D11.bundle
│   │   │   ├── LLB.n72ap.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n72ap.RELEASE.patch
│   │   │   ├── iBoot.n72ap.RELEASE.patch
│   │   │   └── kernelcache.release.patch
│   │   ├── Down_iPod2,1_3.1.3_7E18.bundle
│   │   │   ├── LLB.n72ap.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n72ap.RELEASE.patch
│   │   │   ├── iBoot.n72ap.RELEASE.patch
│   │   │   └── kernelcache.release.patch
│   │   ├── Down_iPod2,1_4.0.2_8A400.bundle
│   │   │   ├── LLB.n72ap.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n72ap.RELEASE.patch
│   │   │   ├── iBoot.n72ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── restoredexternal.patch
│   │   ├── Down_iPod2,1_4.0_8A293.bundle
│   │   │   ├── LLB.n72ap.RELEASE.patch
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n72ap.RELEASE.patch
│   │   │   ├── iBoot.n72ap.RELEASE.patch
│   │   │   ├── kernelcache.release.patch
│   │   │   └── restoredexternal.patch
│   │   ├── Down_iPod2,1_4.1_8B117.bundle
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n72ap.RELEASE.patch
│   │   │   └── restoredexternal.patch
│   │   ├── Down_iPod2,1_4.2.1_8C148.bundle
│   │   │   ├── asr.patch
│   │   │   ├── iBSS.n72ap.RELEASE.patch
│   │   │   └── kernelcache.release.patch
│   │   └── WTF.s5l8900xall.RELEASE.patch
│   ├── patch_64e
│   │   ├── apply_kernel_patches.py
│   │   ├── check_iboot_version.py
│   │   ├── finalize_iboot.py
│   │   ├── get_fwkey.py
│   │   ├── iboot_patchfinder.py
│   │   ├── ios26_kernel_byte_patches.py
│   │   ├── kernel_patchfinder.py
│   │   ├── parse_manifest.py
│   │   ├── preflight.py
│   │   ├── sptm_patchfinder.py
│   │   ├── txm_patchfinder.py
│   │   └── wrap_kernel.py
│   ├── shsh
│   │   ├── 0x7000.shsh
│   │   ├── 0x7001.shsh
│   │   ├── 0x8000.shsh
│   │   ├── 0x8001.shsh
│   │   ├── 0x8003.shsh
│   │   ├── 0x8010.shsh
│   │   ├── 0x8011.shsh
│   │   ├── 0x8012.shsh
│   │   ├── 0x8015.shsh
│   │   ├── 0x8960.shsh
│   │   └── deprecated.txt
│   ├── sshtarlist.txt
│   └── sshtars
│       ├── TrollStore.tar
│       ├── iram.tar.gz
│       ├── jelbrek.tar.xz
│       ├── sbplist.tar
│       ├── sbplist_old.tar
│       ├── ssh32.tar.gz
│       ├── ssh64.tar.gz
│       ├── ssh64e.tar.gz
│       └── ssh_old.tar.gz
├── sshcommand.sh
├── sshrd32.sh
├── sshrd64.sh
├── sshrd64e.sh
└── update.sh

31 directories, 234 files
```

## Compiling
Simply:

```git clone https://github.com/noncodeguy/Ramdisque && cd Ramdisque && ./devtools/distribute.sh```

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