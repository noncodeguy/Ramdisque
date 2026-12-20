import re
import os
import sys
import pyte
import time
import pexpect
import threading
import subprocess 
import tkinter as tk
import tkinter.font as tkfont
from tkinter import simpledialog
from tkinter import messagebox
from tkmacosx import Button
from tkinter import ttk

# 修复 .app 打包后找不到 Homebrew 等命令的问题
env_path = os.environ.get("PATH", "")
os.environ["PATH"] = f"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:{env_path}"

root = tk.Tk()

width = 1600
height = 900

root.title("Ramdisque v1.0")
screen_w = root.winfo_screenwidth()
screen_h = root.winfo_screenheight()
x = (screen_w - width) // 2
y = (screen_h - height) // 2
root.geometry(f"{width}x{height}+{x}+{y}")

MAC_DARK = {
    "window_bg":      "#1E1E1E",   
    "control_bg":     "#3A3A3C",   
    "primary_fg":     "#FFFFFF",   
    "secondary_fg":   "#98989D",   
    "disabled_fg":    "#48484A",   
    "separator":      "#38383A",   
    "btn_blue":       "#0A84FF",   
    "btn_red":        "#FF453A",   
    "btn_active_bg":  "#5A5A5C",  # 普通按下高级灰
    "btn_red_active": "#B32D26",  # 红色按下深红
}

root.configure(bg=MAC_DARK["window_bg"])

# ================= 路径常量定义 =================
if getattr(sys, 'frozen', False):
    APP_CONTENTS = "/Applications/Ramdisque.app/Contents/Ramdisk"
    os.system(f"chmod +x {APP_CONTENTS}/Ramdisk/sshrd 2>/dev/null")
    os.system(f"chmod +x {APP_CONTENTS}/Scripts/dfuhelper 2>/dev/null")
    os.system(f"chmod +x {APP_CONTENTS}/Scripts/erasedfu 2>/dev/null")
else:
    APP_CONTENTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "Contents")

PATH_COMMAND = f"{APP_CONTENTS}/sshcommand.sh"
PATH_SSHRAMDISK = f"{APP_CONTENTS}/sshramdisk"
PATH_HELPER = f"{APP_CONTENTS}/main.shr"

_style = ttk.Style()
_style.theme_use("clam")
_style.configure(
    "Dark.Vertical.TScrollbar",
    background="#3A3A3C", troughcolor="#1E1E1E", bordercolor="#1E1E1E",
    arrowcolor="#98989D", darkcolor="#3A3A3C", lightcolor="#3A3A3C", relief="flat",
)

class PtyTerminal(tk.Frame):
    def __init__(self, master, command="/bin/zsh", font=None, **kwargs):
        super().__init__(master, bg="#1E1E1E", highlightthickness=0, bd=0)
        self.command = command
        self.text = tk.Text(
            self, wrap="char", bg="#1E1E1E", fg="#FFFFFF",
            insertbackground="#FFFFFF", selectbackground="#3A3A3C",
            font=font or ("SF Mono", 12), state="normal",
            highlightthickness=0, bd=0, relief="flat", width=1, height=1, **kwargs
        )
        scrollbar = ttk.Scrollbar(self, orient="vertical", command=self.text.yview, style="Dark.Vertical.TScrollbar")
        self.text.configure(yscrollcommand=scrollbar.set)
        scrollbar.pack(side="right", fill="y")
        self.text.pack(side="left", fill="both", expand=True)
        self.text.focus_set()

        self.screen = pyte.Screen(80, 24)
        self.stream = pyte.ByteStream(self.screen)
        
        env = os.environ.copy()
        env["TERM"] = "xterm-256color"
        env["LANG"] = "en_US.UTF-8"
        
        self.child = pexpect.spawn(self.command, encoding="utf-8", dimensions=(24, 80), env=env)
        self.child.delaybeforesend = 0.05

        self._reader_thread = threading.Thread(target=self._read_loop, daemon=True)
        self._reader_thread.start()

        self.text.bind("<Key>", self._on_key)
        self.text.bind("<Control-c>", lambda e: self._send("\x03"))
        self.text.bind("<Configure>", self._on_resize)

    def _on_resize(self, event):
        if hasattr(self, '_resize_job'):
            self.after_cancel(self._resize_job)
        self._resize_job = self.after(100, lambda: self._do_resize(event.width, event.height))

    def _do_resize(self, width, height):
        cols = max(20, width // 8)
        rows = max(5, height // 16)
        if cols != self.screen.columns or rows != self.screen.lines:
            self.screen.resize(rows, cols)
            self.child.setwinsize(rows, cols)

    def _read_loop(self):
        while True:
            try:
                data = self.child.read_nonblocking(size=4096, timeout=1)
            except pexpect.TIMEOUT:
                continue
            except pexpect.EOF:
                break
            if data:
                self.stream.feed(data.encode("utf-8", errors="replace"))
                self.after(0, self._display)

    def _display(self):
        lines = [self.screen.display[i].rstrip() for i in range(self.screen.lines)]
        content = "\n".join(lines)
        self.text.delete("1.0", "end")
        self.text.insert("1.0", content)
        self.text.see("end")

    def _on_key(self, event):
        char = event.char
        if char:
            self._send(char)
            return "break"
        if event.keysym == "Return":
            self._send("\r")
            return "break"
        elif event.keysym == "BackSpace":
            self._send("\x7f")
            return "break"

    def _send(self, data):
        try:
            self.child.send(data)
        except (OSError, pexpect.EOF):
            pass

    def run_command(self, cmd):
        self.text.focus_set()
        self._send(f"{cmd}\r")

    def interrupt(self):
        self.text.focus_set()
        self._send("\x03")
        self._send("\x03")
        self._send("\r")

# ================= 设备检测逻辑 =================
last_connected_udid = None

def fetch_device_info():
    global last_connected_udid
    try:
        udid_out = subprocess.check_output(["idevice_id", "-l"], text=True, timeout=2).strip()
        if udid_out:
            if udid_out != last_connected_udid:
                out = subprocess.check_output(["ideviceinfo"], text=True, timeout=5)
                def grab(key):
                    m = re.search(rf"^{key}:\s*(.+)$", out, re.MULTILINE)
                    return m.group(1).strip() if m else "-"
                root.after(0, lambda: update_device_info(
                    device=grab("DeviceName"), model=grab("ProductType"),
                    hwmodel=grab("HardwareModel"), chip=grab("HardwarePlatform"),
                    version=grab("ProductVersion"), build=grab("BuildVersion"),
                ))
                last_connected_udid = udid_out
        else:
            if last_connected_udid is not None:
                root.after(0, lambda: update_device_info(
                    device="—", model="-", hwmodel="-", chip="-", version="—", build="—"
                ))
                last_connected_udid = None
    except Exception:
        if last_connected_udid is not None:
            root.after(0, lambda: update_device_info(
                device="—", model="-", hwmodel="-", chip="-", version="—", build="—"
            ))
            last_connected_udid = None

def start_device_watcher():
    def _loop():
        while True:
            fetch_device_info()
            time.sleep(2)
    threading.Thread(target=_loop, daemon=True).start()

# ================= 自定义 UI 组件与弹窗 =================
def show_custom_dialog(title, message, buttons):
    dialog = tk.Toplevel(root)
    dialog.title(title)
    dialog.configure(bg=MAC_DARK["window_bg"])
    dialog.resizable(False, False)
    
    w, h = 480, 220
    ws, hs = dialog.winfo_screenwidth(), dialog.winfo_screenheight()
    dialog.geometry(f"{w}x{h}+{(ws-w)//2}+{(hs-h)//2}")
    
    dialog.transient(root)
    dialog.grab_set()

    tk.Label(dialog, text=title, bg=MAC_DARK["window_bg"], fg=MAC_DARK["primary_fg"],
             font=("SF Pro", 20, "bold"), anchor="w").pack(fill="x", padx=30, pady=(25, 10))
    tk.Label(dialog, text=message, bg=MAC_DARK["window_bg"], fg=MAC_DARK["secondary_fg"],
             font=("SF Pro", 13), anchor="w", justify="left").pack(fill="x", padx=30, pady=(0, 30))

    btn_frame = tk.Frame(dialog, bg=MAC_DARK["window_bg"])
    btn_frame.pack(fill="x", padx=30, pady=(0, 20))

    def close_dialog(action_cmd=None):
        dialog.destroy()
        if action_cmd:
            action_cmd()

    for btn_info in reversed(buttons):
        is_red = btn_info.get("color") == MAC_DARK["btn_red"]
        active_bg = MAC_DARK["btn_red_active"] if is_red else MAC_DARK["btn_active_bg"]
        b = Button(btn_frame, text=btn_info["text"], bg=btn_info.get("color", MAC_DARK["control_bg"]),
                   fg="#FFFFFF", activeforeground="#FFFFFF", borderless=1, padx=20, pady=6,
                   font=("SF Pro", 13), command=lambda info=btn_info: close_dialog(info["cmd"]),
                   activebackground=active_bg, focuscolor="")
        b.pack(side="right", padx=(10, 0))

# ================= UI 构建 =================
tk.Label(root, text="Ramdisque", bg=MAC_DARK["window_bg"], fg=MAC_DARK["primary_fg"],
         font=("SF Mono", 25), anchor="w", justify="left").pack(fill="x", padx=35, pady=(20, 5))

row = tk.Frame(root, bg=MAC_DARK["window_bg"])
row.pack(fill="x", padx=35, pady=(0, 15))
row.grid_columnconfigure(0, weight=1)

tk.Label(row, text="made by dev noncodeguy", bg=MAC_DARK["window_bg"], fg=MAC_DARK["secondary_fg"],
         font=("SF Mono", 13), anchor="w").grid(row=0, column=0, sticky="w")
tk.Label(row, text="v1.0", bg=MAC_DARK["window_bg"], fg=MAC_DARK["secondary_fg"],
         font=("SF Mono", 12), anchor="e").grid(row=0, column=1, sticky="e")

status_row = tk.Frame(root, bg=MAC_DARK["window_bg"])
status_row.pack(fill="x", padx=35, pady=(0, 25))

device_var, model_var, hwmodel_var = tk.StringVar(value="—"), tk.StringVar(value="-"), tk.StringVar(value="-")
chip_var, version_var, build_var = tk.StringVar(value="-"), tk.StringVar(value="—"), tk.StringVar(value="—")

def _status_item(parent, name, var):
    f = tk.Frame(parent, bg=MAC_DARK["window_bg"])
    tk.Label(f, text=name, bg=MAC_DARK["window_bg"], fg=MAC_DARK["secondary_fg"], font=("SF Mono", 13)).pack(side="left")
    tk.Label(f, textvariable=var, bg=MAC_DARK["window_bg"], fg=MAC_DARK["primary_fg"], font=("SF Mono", 13)).pack(side="left", padx=(6, 0))
    return f

_status_item(status_row, "Device:", device_var).pack(side="left", padx=(0, 28))
_status_item(status_row, "Model", model_var).pack(side="left", padx=(0, 28))
_status_item(status_row, "Hardware", hwmodel_var).pack(side="left", padx=(0, 28))
_status_item(status_row, "Chip", chip_var).pack(side="left", padx=(0, 28))
_status_item(status_row, "Version:", version_var).pack(side="left", padx=(0, 28))
_status_item(status_row, "Build:", build_var).pack(side="left")

def update_device_info(device=None, model=None, hwmodel=None, chip=None, version=None, build=None):
    if device is not None: device_var.set(device or "—")
    if model is not None: model_var.set(model or "—")
    if hwmodel is not None: hwmodel_var.set(hwmodel or "—")
    if chip is not None: chip_var.set(chip or "—")
    if version is not None: version_var.set(version or "—")
    if build is not None: build_var.set(build or "—")

# 视图容器
view_container = tk.Frame(root, bg=MAC_DARK["window_bg"])
view_container.pack(fill="x", padx=35, pady=(10, 15))

def create_btn(parent, text, row, col, padx, pady=(0,0), cmd=None, bg=None):
    is_red = bg == MAC_DARK["btn_red"]
    active_bg = MAC_DARK["btn_red_active"] if is_red else MAC_DARK["btn_active_bg"]
    b = Button(parent, text=text, bg=bg or MAC_DARK["control_bg"], fg=MAC_DARK["primary_fg"],
               activeforeground=MAC_DARK["primary_fg"], borderless=1, padx=15, pady=8,
               font=("SF Mono", 13), command=cmd, activebackground=active_bg, focuscolor="")
    b.grid(row=row, column=col, sticky="ew", padx=padx, pady=pady)
    return b

def make_section(parent, title):
    tk.Label(parent, text=title, bg=MAC_DARK["window_bg"], fg=MAC_DARK["secondary_fg"],
             font=("SF Mono", 11, "bold"), anchor="w").pack(fill="x", pady=(15, 4), padx=(2, 0))
    tk.Frame(parent, height=1, bg=MAC_DARK["separator"]).pack(fill="x", pady=(0, 8))

def make_content_grid(parent, btn_data, columns=6):
    frame = tk.Frame(parent, bg=MAC_DARK["window_bg"])
    frame.pack(fill="x", pady=5)
    for i in range(columns):
        frame.grid_columnconfigure(i, weight=1, uniform="content_btn")
        
    for i, (text, cmd, is_red) in enumerate(btn_data):
        r = i // columns
        c = i % columns
        padx = (0, 10) if c == 0 else ((10, 0) if c == columns-1 else (10, 10))
        pady = (0, 12)
        bg_color = MAC_DARK["btn_red"] if is_red else MAC_DARK["control_bg"]
        active_bg = MAC_DARK["btn_red_active"] if is_red else MAC_DARK["btn_active_bg"]
        
        b = Button(frame, text=text, bg=bg_color, fg=MAC_DARK["primary_fg"],
                   activeforeground=MAC_DARK["primary_fg"], borderless=1, padx=15, pady=10,
                   font=("SF Mono", 12), command=cmd, activebackground=active_bg, focuscolor="")
        b.grid(row=r, column=c, sticky="nsew", padx=padx, pady=pady)

# ---------------- 动作绑定函数 ----------------
def act_create_ramdisk():
    force_build = force_build_var.get()
    current_version = version_var.get().strip()
    
    if current_version and current_version not in ["-", "—"]:
        cmd = "make-force" if force_build else "make"
        terminals.run_command(f"clear && bash {PATH_HELPER} {cmd}")
    else:
        version = simpledialog.askstring(
            "Create Ramdisk", 
            "Device version not detected.\nPlease enter Ramdisk Version (e.g., 16.0):", 
            parent=root
        )
        if version:
            force_arg = " --force-build" if force_build else ""
            terminals.run_command(f"clear && bash {PATH_COMMAND} {version.strip()}{force_arg}")

def act_install_trollstore(mode="new"):
    app = simpledialog.askstring(
        "TrollStore Target App",
        "Enter the app name to replace (leave blank for Tips):\n"
        "Make sure the first letter is capitalized (e.g. Stocks)",
        initialvalue="Tips",
        parent=root
    )
    if app is None:
        return
    app = app.strip() or "Tips"
    if mode == "old":
        terminals.run_command(f"clear && bash {PATH_COMMAND} install-trollstore-old {app}")
    else:
        terminals.run_command(f"clear && bash {PATH_COMMAND} install-trollstore {app}")

def act_wip():
    show_custom_dialog(
        "Working in Progress...",
        "This feature isn't supported... (by now)",
        [{"text": "Go Back", "color": MAC_DARK["btn_blue"], "cmd": None}]
    )

def confirm_erase(command_to_run):
    step1 = messagebox.askyesno(
        title="Erase It?",
        message="If you clicked on this button by accident, please select 'No'.\n\nIf not, click 'Yes'.",
        icon='warning',
        parent=root
    )
    if not step1:
        return

    step2 = messagebox.askyesno(
        title="Please Think Twice.",
        message="If you erase your device right now, all of your data will be destroyed.\n\nIt can't be undone.",
        icon='warning',
        parent=root
    )
    if not step2:
        return

    terminals.run_command(f"clear && {command_to_run}")

def confirm_data_op(command_to_run):
    step1 = messagebox.askyesno(
        title="Before You Proceed...",
        message=(
            "This option might cause bootloop.\n\n"
            "If you want to backup your device's data PROPERLY, please use "
            "3uTools, iTunes on Windows, or Finder on macOS.\n\n"
            "Bootloops are irreversible. Please think twice before proceeding.\n\n"
            "Click No to stop, Yes to continue."
        ),
        icon='warning',
        parent=root
    )
    if not step1:
        return

    def do_exec():
        terminals.run_command(f"clear && {command_to_run}")

    show_custom_dialog(
        "LAST WARNING",
        "If bootloop occurs, the only way to fix it is through DFU erase \n\n"
        "(if you want to keep your version), or restore to the latest version.\n\n"
        "You will be in charge of all consequences.",
        [
            {"text": "No, Cancel", "color": MAC_DARK["control_bg"], "cmd": None},
            {"text": "Yes, Proceed", "color": MAC_DARK["btn_red"], "cmd": do_exec},
        ]
    )

def act_connect_ssh():
    ssh_cmd = f"bash {PATH_COMMAND} ssh"
    try:
        subprocess.run([
            "osascript", 
            "-e", f'tell application "Terminal" to do script "{ssh_cmd}"',
            "-e", 'tell application "Terminal" to activate'
        ], check=True)
    except Exception as e:
        print("Failed to open Terminal.app:", e)

# ---------------- 视图 1：主菜单 ----------------
main_menu_frame = tk.Frame(view_container, bg=MAC_DARK["window_bg"])
for i in range(4):
    main_menu_frame.grid_columnconfigure(i, weight=1, uniform="main_btn")

create_btn(main_menu_frame, "Create New Ramdisk", 0, 0, (0, 5), (0, 10), cmd=act_create_ramdisk)
create_btn(main_menu_frame, "Boot Ramdisk", 0, 1, (5, 5), (0, 10), cmd=lambda: terminals.run_command(f"clear && bash {PATH_HELPER} dfu && bash {PATH_HELPER} boot"))
create_btn(main_menu_frame, "Manage Ramdisks", 0, 2, (5, 5), (0, 10), cmd=lambda: terminals.run_command(f"open {PATH_SSHRAMDISK}"))

btn_util = Button(main_menu_frame, text="Ramdisk Utilities Menu →", bg="#48484A", fg=MAC_DARK["primary_fg"],
                  activeforeground=MAC_DARK["primary_fg"], borderless=1, padx=10, pady=8,
                  font=("SF Mono", 12, "bold"), command=lambda: show_view("page2"),
                  activebackground=MAC_DARK["btn_active_bg"], focuscolor="")
btn_util.grid(row=0, column=3, sticky="ew", padx=(5, 0), pady=(0, 10))

create_btn(main_menu_frame, "Exit Recovery", 1, 0, (0, 5), (0,0),
           cmd=lambda: terminals.run_command(f"clear && bash {PATH_HELPER} exitrec"))
create_btn(main_menu_frame, "Connect to SSH", 1, 1, (5, 5), (0,0),
           cmd=act_connect_ssh)
create_btn(main_menu_frame, "Exit Task", 1, 2, (5, 5), (0,0),
           cmd=lambda: terminals.interrupt())
create_btn(main_menu_frame, "DFU Erase (pwnDFU)", 1, 3, (5, 5), (0,0),
           cmd=lambda: confirm_erase(f"bash {PATH_HELPER} erasedfu"),
           bg=MAC_DARK["btn_red"])

# 增加 Force Build 复选框 (放在第 2 行)
force_build_var = tk.BooleanVar(value=False)
chk_force = tk.Checkbutton(
    main_menu_frame, text="Forcibly Remake Ramdisk", variable=force_build_var,
    bg=MAC_DARK["window_bg"], fg=MAC_DARK["primary_fg"],
    selectcolor=MAC_DARK["control_bg"], activebackground=MAC_DARK["window_bg"], 
    activeforeground=MAC_DARK["primary_fg"], font=("SF Mono", 12)
)
chk_force.grid(row=2, column=0, columnspan=4, sticky="w", pady=(10, 0))

# ---------------- 视图 2：基础工具页 (Misc & Data) ----------------
page2_frame = tk.Frame(view_container, bg=MAC_DARK["window_bg"])

top_bar2 = tk.Frame(page2_frame, bg=MAC_DARK["window_bg"])
top_bar2.pack(fill="x", pady=(0, 5))
Button(top_bar2, text="← Main Menu", bg="#48484A", fg=MAC_DARK["primary_fg"], activeforeground=MAC_DARK["primary_fg"],
       borderless=1, padx=15, pady=6, font=("SF Mono", 12, "bold"), command=lambda: show_view("main"),
       activebackground=MAC_DARK["btn_active_bg"], focuscolor="").pack(side="left")
Button(top_bar2, text="Advanced Tools →", bg="#48484A", fg=MAC_DARK["primary_fg"], activeforeground=MAC_DARK["primary_fg"],
       borderless=1, padx=15, pady=6, font=("SF Mono", 12, "bold"), command=lambda: show_view("page3"),
       activebackground=MAC_DARK["btn_active_bg"], focuscolor="").pack(side="right")

make_section(page2_frame, "Miscellaneous")
misc_btns = [
    ("Reboot Device", lambda: terminals.run_command(f"bash {PATH_COMMAND} reboot"), False),
    ("Disable OTA + Reset", lambda: terminals.run_command(f"bash {PATH_COMMAND} disable-otareset"), False),
    ("Disable OTA", lambda: terminals.run_command(f"bash {PATH_COMMAND} disable-ota"), False),
    ("Disable Reset", lambda: terminals.run_command(f"bash {PATH_COMMAND} disable-reset"), False),
    ("Dump SHSH Blobs", lambda: terminals.run_command(f"bash {PATH_COMMAND} dump-blobs"), False),
    ("Dump Baseband", act_wip, False),
    ("Update Device Time", lambda: terminals.run_command(f"bash {PATH_COMMAND} update-time"), False),
    ("Clear NVRAM", lambda: terminals.run_command(f"bash {PATH_COMMAND} clear-nvram"), False),
    ("Get Device Version", lambda: terminals.run_command(f"bash {PATH_COMMAND} get-version"), False),
    ("Fix SSH Connection", lambda: terminals.run_command(f"bash rm -vrf ./ssh"), False),
    ("Reserved", act_wip, False),
    ("Reserved", act_wip, False)
]
make_content_grid(page2_frame, misc_btns, columns=6)

make_section(page2_frame, "Data Management")
data_btns = [
    ("Backup Activation", lambda: terminals.run_command(f"bash {PATH_COMMAND} backup-activation"), False),
    ("Restore Activation", lambda: terminals.run_command(f"bash {PATH_COMMAND} restore-activation"), False),
    ("Backup Activation HFS", lambda: terminals.run_command(f"bash {PATH_COMMAND} backup-activation-hfs"), False),
    ("Restore Activation HFS", lambda: terminals.run_command(f"bash {PATH_COMMAND} restore-activation-hfs"), False),
    ("Dump All Disk Data", lambda: confirm_data_op(f"bash {PATH_COMMAND} dump-nand"), False),
    ("Restore All Disk Data", lambda: confirm_data_op(f"bash {PATH_COMMAND} restore-nand"), False),
    ("Dump User Data Partition", lambda: confirm_data_op(f"bash {PATH_COMMAND} dump-disk0s1s1"), False),
    ("Restore User Data Partition", lambda: confirm_data_op(f"bash {PATH_COMMAND} restore-disk0s1s1"), False),
    ("Dump System Partition", lambda: confirm_data_op(f"bash {PATH_COMMAND} dump-disk0s1s2"), False),
    ("Restore System Partition", lambda: confirm_data_op(f"bash {PATH_COMMAND} restore-disk0s1s2"), False),
    ("Erase Device (iOS 9+)", lambda: confirm_erase(f"bash {PATH_COMMAND} reset"), True),
    ("Erase Device (iOS 8-)", lambda: confirm_erase(f"bash {PATH_COMMAND} reset78"), True),
]
make_content_grid(page2_frame, data_btns, columns=6)

# ---------------- 视图 3：高级工具页 (Installers & Illegal) ----------------
page3_frame = tk.Frame(view_container, bg=MAC_DARK["window_bg"])

top_bar3 = tk.Frame(page3_frame, bg=MAC_DARK["window_bg"])
top_bar3.pack(fill="x", pady=(0, 5))
Button(top_bar3, text="← Main Menu", bg="#48484A", fg=MAC_DARK["primary_fg"], activeforeground=MAC_DARK["primary_fg"],
       borderless=1, padx=15, pady=6, font=("SF Mono", 12, "bold"), command=lambda: show_view("main"),
       activebackground=MAC_DARK["btn_active_bg"], focuscolor="").pack(side="left")
Button(top_bar3, text="← Basic Tools", bg="#48484A", fg=MAC_DARK["primary_fg"], activeforeground=MAC_DARK["primary_fg"],
       borderless=1, padx=15, pady=6, font=("SF Mono", 12, "bold"), command=lambda: show_view("page2"),
       activebackground=MAC_DARK["btn_active_bg"], focuscolor="").pack(side="right")

make_section(page3_frame, "Installers")
inst_btns = [
    ("Install TrollStore (Installer)", lambda: act_install_trollstore("old"), False),
    ("Install TrollStore (Helper)", lambda: act_install_trollstore("new"), False),
    ("Legacy Jailbreak", act_wip, False),
    ("Install Bootstrap (iOS 7-9)", act_wip, False),
    ("Install Untether (iOS 7)", act_wip, False),
    ("Install OpenSSH (iOS 10-)", act_wip, False)
]
make_content_grid(page3_frame, inst_btns, columns=6)

make_section(page3_frame, "Acts Might Be Illegal...")
illegal_btns = [
    ("Brute Force Passcode (iOS 7/8)", lambda: terminals.run_command(f"bash {PATH_COMMAND} brute-force"), False),
    ("Erase Setup.app", lambda: terminals.run_command(f"bash {PATH_COMMAND} erase-setup"), False),
    ("Disable Thermal Monitor", lambda: terminals.run_command(f"bash {PATH_COMMAND} disable-thermalmonitord"), False),
    ("Remove iCloud Account", lambda: terminals.run_command(f"bash {PATH_COMMAND} remove-icloud"), False),
    ("Skip Setup Steps", lambda: terminals.run_command(f"bash {PATH_COMMAND} skip-setup"), False),
    ("MobileGestalt Bypass", act_wip, False)
]
make_content_grid(page3_frame, illegal_btns, columns=6)

# ---------------- 页面切换逻辑 ----------------
def show_view(view_name):
    main_menu_frame.pack_forget()
    page2_frame.pack_forget()
    page3_frame.pack_forget()
    
    if view_name == "main":
        main_menu_frame.pack(fill="x")
    elif view_name == "page2":
        page2_frame.pack(fill="x")
    elif view_name == "page3":
        page3_frame.pack(fill="x")

show_view("main")

# ================= 分割线与终端 =================
tk.Frame(root, height=1, bg="#38383A").pack(fill="x", padx=35, pady=(0, 15))

right_frame = tk.Frame(root, bg="#1E1E1E")
right_frame.pack(fill="both", expand=True, padx=35, pady=(0, 25))

terminals = PtyTerminal(right_frame, command="/bin/zsh", font=("SF Mono", 12))
terminals.pack(fill="both", expand=True)

start_device_watcher()
root.mainloop()