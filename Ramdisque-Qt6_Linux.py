import sys
import os
import re
import time
import shutil
import subprocess
import threading
import shlex
import platform
from PyQt6.QtWidgets import (
    QApplication, QWidget, QVBoxLayout, QHBoxLayout, QGridLayout, QMessageBox, QDialog,
    QLabel, QPushButton, QStackedWidget, QFrame, QSizePolicy, QCheckBox, QTextEdit, QLineEdit,
    QScrollArea
)
from PyQt6.QtGui import (
    QFont, QPixmap, QFontMetrics, QTextCursor, QColor, QTextCharFormat, QFontInfo
)
from PyQt6.QtCore import Qt, pyqtSignal, QProcess, QProcessEnvironment

# ================= 路径常量定义 (Linux) =================
# If you're a developer and you're gonna test the scripts, set this to 1
# If you wanna create your own distribution package and stuff the compiled binary inside the app for end users, set this to 0
# this will control how this script recognizes the file tree
# set to 1 - icons in ./icons, scripts/bins/resources in ./bin ./resources ./*.sh
# set to 0 - icons in ramdisquedata/icons, scripts/bins/resources in ramdisquedata/Ramdisk/bin ramdisquedata/Ramdisk/resources ramdisquedata/Ramdisk/*.sh
# make sure to set as 0 when compile, you definitely don't wanna see no such file or directory!
isInDevelopmentMode = 0

if getattr(sys, "frozen", False):
    APP_DIR = os.path.dirname(os.path.abspath(sys.executable))
else:
    APP_DIR = os.path.dirname(os.path.abspath(__file__))


def _resolve_linux_paths():
    if isInDevelopmentMode == 1:
        root_dir = APP_DIR
        base_dir = APP_DIR
        icons_dir = os.path.join(APP_DIR, "icons")
        if not os.path.isdir(icons_dir):
            alt = os.path.join(APP_DIR, "icon")
            if os.path.isdir(alt):
                icons_dir = alt
        pic_dir = icons_dir
        config_dir = os.path.join(base_dir, ".appconfig")
    else:
        root_dir = os.environ.get("RAMDISQUE_ROOT") or os.path.join(APP_DIR, "ramdisquedata")
        base_dir = os.path.join(root_dir, "Ramdisk")
        pic_dir = os.path.join(root_dir, "icons")
        config_dir = os.path.join(root_dir, ".appconfig")
    return root_dir, base_dir, pic_dir, config_dir


ROOT_DIR, BASE_DIR, PIC_DIR, CONFIG_DIR = _resolve_linux_paths()

if isInDevelopmentMode == 0:
    for d in (ROOT_DIR, BASE_DIR, PIC_DIR, CONFIG_DIR):
        try:
            os.makedirs(d, exist_ok=True)
        except OSError as e:
            print(f"[Ramdisque] Cannot create {d}: {e}\n"
                  f"[Ramdisque] Put the binary in a writable directory, or set RAMDISQUE_ROOT.")
else:
    for d in (CONFIG_DIR,):
        try:
            os.makedirs(d, exist_ok=True)
        except OSError as e:
            print(f"[Ramdisque] Cannot create {d}: {e}")

PATH_COMMAND = os.path.join(BASE_DIR, "sshcommand.sh")
PATH_SSHRAMDISK = os.path.join(BASE_DIR, "sshramdisk")
PATH_MAIN = os.path.join(BASE_DIR, "main.sh")

# 二进制必须在 bin/Linux/<uname -m>/
LINUX_BIN_DIR = os.path.join(BASE_DIR, "bin", "Linux", platform.machine())
USBMUXD_BIN = os.path.join(LINUX_BIN_DIR, "usbmuxd")

LINUX_PATH = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

_SUDO_PASSWORD = None


def _password_file():
    return os.path.join(CONFIG_DIR, "linuxPassword")


def _load_password():
    p = _password_file()
    if not os.path.isfile(p):
        return None
    try:
        with open(p, "r", encoding="utf-8") as f:
            s = f.read().strip()
        return s or None
    except OSError:
        return None


def _save_password(pwd):
    p = _password_file()
    try:
        with open(p, "w", encoding="utf-8") as f:
            f.write(pwd)
        os.chmod(p, 0o600)
    except OSError as e:
        print(f"[Ramdisque] Cannot save password: {e}")


def validate_sudo_password(pwd):
    """返回 True=正确, False=错误, None=无法验证"""
    sudo = shutil.which("sudo")
    if not sudo:
        return None
    try:
        proc = subprocess.run(
            [sudo, "-k", "-S", "-v"],
            input=pwd + "\n",
            capture_output=True,
            text=True,
            timeout=8,
        )
        return proc.returncode == 0
    except Exception:
        return None


def _sudo_run(args, timeout=10, capture=True):
    """用已保存的 sudo 密码执行命令（-S + 空 prompt）。"""
    sudo = shutil.which("sudo")
    if not sudo:
        print("[Ramdisque] sudo not found")
        return None
    try:
        return subprocess.run(
            [sudo, "-S", "-k", "-p", ""] + list(args),
            input=(_SUDO_PASSWORD or "") + "\n",
            text=True,
            capture_output=capture,
            timeout=timeout,
        )
    except Exception as e:
        print(f"[Ramdisque] sudo run failed: {e}")
        return None


def _kill_all_usbmuxd():
    """彻底杀掉所有 usbmuxd（包括 systemd socket 激活的）。"""
    _sudo_run(["pkill", "-9", "-x", "usbmuxd"], timeout=5)
    _sudo_run(["killall", "-9", "usbmuxd"], timeout=5)
    _sudo_run(["systemctl", "stop", "usbmuxd.service"], timeout=10)
    _sudo_run(["systemctl", "stop", "usbmuxd.socket"], timeout=10)
    _sudo_run(["rm", "-f", "/var/run/usbmuxd"], timeout=5)
    time.sleep(0.5)


def start_usbmuxd():
    """彻底杀掉旧 usbmuxd，再以 root 后台启动自带 usbmuxd。"""
    if not _SUDO_PASSWORD:
        print("[Ramdisque] No sudo password, skip starting usbmuxd")
        return False
    if not os.path.isfile(USBMUXD_BIN):
        print(f"[Ramdisque] Bundled usbmuxd not found: {USBMUXD_BIN}")
        return False

    try:
        os.chmod(USBMUXD_BIN, os.stat(USBMUXD_BIN).st_mode | 0o111)
    except OSError:
        pass

    _kill_all_usbmuxd()

    log_path = "/tmp/ramdisque-usbmuxd.log"
    # -f: 前台运行；-u root: 不降权，保证 USB 权限；setsid 彻底脱离 sudo 会话
    script = (
        f"setsid {shlex.quote(USBMUXD_BIN)} -f -u root "
        f"</dev/null >{shlex.quote(log_path)} 2>&1 &"
    )
    _sudo_run(["bash", "-c", script], timeout=10)

    ok = False
    for _ in range(30):
        time.sleep(0.2)
        chk = subprocess.run(["pgrep", "-x", "usbmuxd"], capture_output=True)
        if chk.returncode == 0 and os.path.exists("/var/run/usbmuxd"):
            ok = True
            break

    if ok:
        print("[Ramdisque] usbmuxd started")
        return True

    print(f"[Ramdisque] usbmuxd failed to start, check {log_path}")
    try:
        with open(log_path, "r", errors="ignore") as f:
            tail = f.read()[-800:]
        print("[Ramdisque] usbmuxd log tail:\n" + tail)
    except OSError:
        pass
    return False


def stop_usbmuxd():
    """退出时彻底停掉 usbmuxd。"""
    _kill_all_usbmuxd()
    print("[Ramdisque] usbmuxd stopped")


def chmod_scripts():
    bin_root = os.path.join(BASE_DIR, "bin")
    bin_prefix = bin_root + os.sep
    for root, dirs, files in os.walk(BASE_DIR):
        in_bin = (root == bin_root) or root.startswith(bin_prefix)
        for f in files:
            p = os.path.join(root, f)
            if f.endswith(".sh") or in_bin:
                try:
                    os.chmod(p, os.stat(p).st_mode | 0o111)
                except OSError:
                    pass


chmod_scripts()


def xdg_open(path):
    try:
        subprocess.Popen(["xdg-open", path])
    except FileNotFoundError:
        print("xdg-open not found; cannot open", path)


def _sh_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def open_terminal(cmd):
    env = os.environ.copy()
    if _SUDO_PASSWORD:
        env["linuxPassword"] = _SUDO_PASSWORD
    candidates = [
        ("gnome-terminal", ["gnome-terminal", "--", "bash", "-c", cmd]),
        ("konsole", ["konsole", "-e", "bash", "-c", cmd]),
        ("xfce4-terminal", ["xfce4-terminal", "-e", f"bash -c {_sh_quote(cmd)}"]),
        ("alacritty", ["alacritty", "-e", "bash", "-c", cmd]),
        ("kitty", ["kitty", "bash", "-c", cmd]),
        ("xterm", ["xterm", "-e", "bash", "-c", cmd]),
    ]
    for name, argv in candidates:
        if shutil.which(name):
            try:
                subprocess.Popen(argv, env=env)
                return True
            except Exception as e:
                print(f"Failed to launch {name}: {e}")
                continue
    if shutil.which("x-terminal-emulator"):
        try:
            subprocess.Popen(["x-terminal-emulator", "-e", "bash", "-c", cmd], env=env)
            return True
        except Exception as e:
            print(f"Failed to launch x-terminal-emulator: {e}")
    print("No terminal emulator found. Command:", cmd)
    return False


def _find_idevice_tool(name):
    # 1. 优先用 bin/Linux/$(uname -m) 里的自带 ELF
    bundled = os.path.join(LINUX_BIN_DIR, name)
    if os.path.isfile(bundled) and os.access(bundled, os.X_OK):
        try:
            with open(bundled, "rb") as f:
                if f.read(4) == b"\x7fELF":
                    return bundled
        except OSError:
            pass
    # 2. 退回系统 PATH
    sys_tool = shutil.which(name)
    if sys_tool:
        return sys_tool
    # 3. 旧位置兜底
    for p in (f"{BASE_DIR}/bin/{name}", f"{BASE_DIR}/{name}"):
        if os.path.isfile(p) and os.access(p, os.X_OK):
            try:
                with open(p, "rb") as f:
                    if f.read(4) == b"\x7fELF":
                        return p
            except OSError:
                pass
    return None


def _linux_extra_lib_path():
    dirs = [
        os.path.join(LINUX_BIN_DIR, "lib"),
        LINUX_BIN_DIR,
        os.path.join(BASE_DIR, "lib"),
        os.path.join(BASE_DIR, "bin"),
    ]
    has_so = False
    for d in dirs:
        if os.path.isdir(d):
            try:
                for f in os.listdir(d):
                    if f.endswith(".so") or ".so." in f:
                        has_so = True
                        break
            except OSError:
                pass
    if not has_so:
        return ""
    return ":".join(d for d in dirs if os.path.isdir(d))


def dark_question(parent, title, text):
    dialog = QDialog(parent)
    dialog.setWindowTitle(title)
    dialog.setModal(True)
    dialog.setFixedWidth(400)
    dialog.setStyleSheet("""
        QDialog { background-color: #2C2C2C; font-family: "Noto Sans", "DejaVu Sans", "Liberation Sans", Arial; }
        QLabel { color: white; }
    """)
    layout = QVBoxLayout(dialog)
    layout.setContentsMargins(30, 30, 30, 24)
    layout.setSpacing(16)
    lbl = QLabel(text)
    lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
    lbl.setWordWrap(True)
    lbl.setStyleSheet("font-size: 13px;")
    layout.addWidget(lbl)
    btns = QHBoxLayout()
    btns.setSpacing(16)
    no_btn = QPushButton("No")
    no_btn.setFixedHeight(28)
    no_btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
    no_btn.setCursor(Qt.CursorShape.PointingHandCursor)
    no_btn.setStyleSheet("""
        QPushButton { background-color: #555555; color: white; border-radius: 6px; font-size: 12px; border: none; }
        QPushButton:hover { background-color: #666666; }
    """)
    yes_btn = QPushButton("Yes")
    yes_btn.setFixedHeight(28)
    yes_btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
    yes_btn.setCursor(Qt.CursorShape.PointingHandCursor)
    yes_btn.setStyleSheet("""
        QPushButton { background-color: #007AFF; color: white; border-radius: 6px; font-size: 12px; border: none; }
        QPushButton:hover { background-color: #1A8AFF; }
    """)
    btns.addWidget(no_btn)
    btns.addWidget(yes_btn)
    layout.addLayout(btns)
    no_btn.clicked.connect(dialog.reject)
    yes_btn.clicked.connect(dialog.accept)
    return dialog.exec() == QDialog.DialogCode.Accepted


FONT_FAMILIES = ["Noto Sans", "DejaVu Sans", "Ubuntu", "Cantarell", "Liberation Sans", "Arial"]
MONO_FAMILIES = ["Noto Sans Mono", "DejaVu Sans Mono", "Ubuntu Mono", "Liberation Mono", "Monospace"]


def make_font(families, px=None, weight=None):
    f = QFont()
    f.setFamilies(families)
    if px is not None:
        f.setPixelSize(px)
    if weight is not None:
        f.setWeight(weight)
    return f


# ================= 自定义输入弹窗 =================
class CustomInputDialog(QDialog):
    def __init__(self, title, text, parent=None, password_mode=False, ok_text="OK"):
        super().__init__(parent)
        self.setWindowTitle(title)
        self.setModal(True)
        self.setFixedWidth(450)
        est_lines = max(2, sum(max(1, (len(line) // 42) + 1) for line in (text.splitlines() or [""])))
        h = 160 + est_lines * 20
        self.setFixedHeight(min(max(h, 220), 420))
        self.setSizeGripEnabled(False)

        self.setStyleSheet("""
            QDialog {
                background-color: #2C2C2C;
                font-family: "Noto Sans", "DejaVu Sans", "Liberation Sans", Arial;
            }
            QLabel { color: white; }
        """)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(30, 30, 30, 24)
        layout.setSpacing(16)

        text_lbl = QLabel(text)
        text_lbl.setStyleSheet("font-size: 13px;")
        text_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        text_lbl.setWordWrap(True)

        self.input_field = QLineEdit()
        self.input_field.setFixedHeight(32)
        self.input_field.setStyleSheet("""
            QLineEdit {
                background-color: #1E1E1E;
                color: white;
                border: 1px solid #555555;
                border-radius: 6px;
                padding: 0 10px;
                font-family: "Noto Sans Mono", "DejaVu Sans Mono", "Liberation Mono", monospace;
                font-size: 13px;
            }
            QLineEdit:focus { border: 1px solid #007AFF; }
        """)
        if password_mode:
            self.input_field.setEchoMode(QLineEdit.EchoMode.Password)

        btn_layout = QHBoxLayout()
        btn_layout.setSpacing(16)

        cancel_btn = QPushButton("Cancel")
        cancel_btn.setFixedHeight(28)
        cancel_btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        cancel_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        cancel_btn.setStyleSheet("""
            QPushButton { background-color: #555555; color: white; border-radius: 6px; font-size: 12px; border: none; }
            QPushButton:hover { background-color: #666666; }
            QPushButton:pressed { background-color: #444444; }
        """)

        ok_btn = QPushButton(ok_text)
        ok_btn.setFixedHeight(28)
        ok_btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        ok_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        ok_btn.setStyleSheet("""
            QPushButton { background-color: #007AFF; color: white; border-radius: 6px; font-size: 12px; font-weight: bold; border: none; }
            QPushButton:hover { background-color: #1A8AFF; }
            QPushButton:pressed { background-color: #0066CC; }
        """)

        btn_layout.addWidget(cancel_btn)
        btn_layout.addWidget(ok_btn)

        layout.addWidget(text_lbl)
        layout.addWidget(self.input_field)
        layout.addLayout(btn_layout)

        cancel_btn.clicked.connect(self.reject)
        ok_btn.clicked.connect(self.accept)
        self.input_field.returnPressed.connect(self.accept)

    def get_text(self):
        return self.input_field.text().strip()


# ================= 进程运行提示窗 (带实时日志) =================
class RunningDialog(QDialog):
    exit_requested = pyqtSignal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowFlags(
            Qt.WindowType.Dialog
            | Qt.WindowType.FramelessWindowHint
            | Qt.WindowType.WindowStaysOnTopHint
        )
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground)

        self.log_font = make_font(MONO_FAMILIES, 12)
        fm = QFontMetrics(self.log_font)
        char_width = fm.horizontalAdvance("M")
        char_height = fm.lineSpacing()

        text_width = char_width * 80 + 20
        text_height = char_height * 40 + 10

        self.window_width = text_width + 40
        self.window_height = text_height + 120

        self.setFixedSize(self.window_width, self.window_height)
        self._drag_pos = None
        self.is_done = False

        self.frame = QFrame(self)
        self.frame.setGeometry(0, 0, self.window_width, self.window_height)
        self.frame.setStyleSheet("""
            QFrame {
                background-color: #2C2C2C;
                border-radius: 8px;
                border: 1px solid #444444;
            }
        """)

        layout = QVBoxLayout(self.frame)
        layout.setContentsMargins(20, 20, 20, 20)
        layout.setSpacing(15)

        self.title_lbl = QLabel("In progress...")
        title_font = make_font(FONT_FAMILIES, 18, QFont.Weight.Bold)
        self.title_lbl.setFont(title_font)
        self.title_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.title_lbl.setStyleSheet("color: white; background: transparent; border: none;")

        self.log_text = QTextEdit()
        self.log_text.setReadOnly(True)
        self.log_text.setFont(self.log_font)
        self.log_text.setStyleSheet("""
            QTextEdit {
                background-color: #1E1E1E;
                color: #CCCCCC;
                border: 1px solid #333333;
                border-radius: 6px;
                padding: 8px;
            }
            QScrollBar:vertical {
                border: none;
                background: #1E1E1E;
                width: 12px;
                margin: 0px;
            }
            QScrollBar::handle:vertical {
                background: #444444;
                min-height: 20px;
                border-radius: 6px;
            }
            QScrollBar::handle:vertical:hover { background: #555555; }
            QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {
                border: none;
                background: none;
            }
        """)
        self.log_text.setFixedSize(text_width, text_height)

        self.exit_btn = QPushButton("Exit Task")
        self.exit_btn.setFixedHeight(32)
        self.exit_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.exit_btn.setStyleSheet("""
            QPushButton { background-color: #555555; color: white; border-radius: 6px; font-size: 13px; border: none; }
            QPushButton:hover { background-color: #666666; }
            QPushButton:pressed { background-color: #444444; }
        """)
        self.exit_btn.clicked.connect(self.exit_requested.emit)

        log_layout = QHBoxLayout()
        log_layout.addStretch()
        log_layout.addWidget(self.log_text)
        log_layout.addStretch()

        layout.addWidget(self.title_lbl)
        layout.addLayout(log_layout)
        layout.addWidget(self.exit_btn)

    def set_done_state(self):
        self.is_done = True
        self.title_lbl.setText("Task Done. Read the log if there's any errors.")
        self.exit_btn.setText("Close")
        self.exit_btn.setStyleSheet("""
            QPushButton { background-color: #007AFF; color: white; border-radius: 6px; font-size: 13px; font-weight: bold; border: none; }
            QPushButton:hover { background-color: #1A8AFF; }
            QPushButton:pressed { background-color: #0066CC; }
        """)

    def get_ansi_color(self, code):
        basic_colors = {
            0: "#000000", 1: "#800000", 2: "#008000", 3: "#808000",
            4: "#000080", 5: "#800080", 6: "#008080", 7: "#c0c0c0",
            8: "#808080", 9: "#FF453A", 10: "#32D74B", 11: "#FFD60A",
            12: "#0A84FF", 13: "#BF5AF2", 14: "#64D2FF", 15: "#FFFFFF"
        }
        if code in basic_colors:
            return QColor(basic_colors[code])
        if 16 <= code <= 231:
            code -= 16
            r = (code // 36) * 51
            g = ((code % 36) // 6) * 51
            b = (code % 6) * 51
            return QColor(r, g, b)
        if 232 <= code <= 255:
            gray = 8 + (code - 232) * 10
            return QColor(gray, gray, gray)
        return QColor("#CCCCCC")

    def append_log(self, text):
        cursor = self.log_text.textCursor()
        cursor.movePosition(QTextCursor.MoveOperation.End)
        parts = re.split(r'(\x1b\[[0-9;]*m|\x1b\([A-Za-z0-9])', text)
        fmt = QTextCharFormat()
        fmt.setForeground(QColor("#CCCCCC"))
        for part in parts:
            if not part:
                continue
            if part.startswith('\x1b['):
                codes_str = part[2:-1]
                if not codes_str:
                    fmt.setForeground(QColor("#CCCCCC"))
                    continue
                codes = codes_str.split(';')
                i = 0
                while i < len(codes):
                    c = codes[i]
                    if c == '0' or c == '':
                        fmt.setForeground(QColor("#CCCCCC"))
                        i += 1
                    elif c == '38' and i + 2 < len(codes) and codes[i + 1] == '5':
                        color_idx = int(codes[i + 2])
                        fmt.setForeground(self.get_ansi_color(color_idx))
                        i += 3
                    elif c == '39':
                        fmt.setForeground(QColor("#CCCCCC"))
                        i += 1
                    elif c.isdigit() and int(c) in range(30, 38):
                        fmt.setForeground(self.get_ansi_color(int(c) - 30))
                        i += 1
                    elif c.isdigit() and int(c) in range(90, 98):
                        fmt.setForeground(self.get_ansi_color(int(c) - 90 + 8))
                        i += 1
                    else:
                        i += 1
            elif part.startswith('\x1b('):
                pass
            else:
                cursor.insertText(part, fmt)
        self.log_text.setTextCursor(cursor)
        scrollbar = self.log_text.verticalScrollBar()
        scrollbar.setValue(scrollbar.maximum())

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self._drag_pos = event.globalPosition().toPoint() - self.pos()
            event.accept()

    def mouseMoveEvent(self, event):
        if self._drag_pos and event.buttons() == Qt.MouseButton.LeftButton:
            self.move(event.globalPosition().toPoint() - self._drag_pos)
            event.accept()


# ================= 主界面 =================
class MainPage(QWidget):
    def __init__(self, show_utilities_cb, show_settings_cb, run_cmd_cb, get_settings_cb):
        super().__init__()
        self.show_utilities_cb = show_utilities_cb
        self.show_settings_cb = show_settings_cb
        self.run_cmd_cb = run_cmd_cb
        self.get_settings_cb = get_settings_cb

        root = QVBoxLayout(self)
        root.setContentsMargins(0, 0, 0, 0)
        root.setSpacing(0)

        w1 = QWidget()
        w1.setFixedHeight(70)
        l1 = QVBoxLayout(w1)
        l1.setContentsMargins(0, 0, 0, 0)
        l1.setSpacing(5)
        l1.addStretch()

        title_font = make_font(FONT_FAMILIES, 28)
        self.title = QLabel("Ramdisque")
        self.title.setFont(title_font)
        self.title.setAlignment(Qt.AlignmentFlag.AlignHCenter)

        sub_font = make_font(MONO_FAMILIES, 13, QFont.Weight.Light)
        self.subtitle = QLabel("made by dev noncodeguy")
        self.subtitle.setFont(sub_font)
        self.subtitle.setAlignment(Qt.AlignmentFlag.AlignHCenter)
        self.subtitle.setStyleSheet("color: #8E8E93;")

        l1.addWidget(self.title)
        l1.addWidget(self.subtitle)
        root.addWidget(w1)

        w_info = QWidget()
        w_info.setFixedHeight(40)
        l_info = QVBoxLayout(w_info)
        l_info.setContentsMargins(0, 10, 0, 10)

        info_font = make_font(FONT_FAMILIES, 15)
        self.device_lbl = QLabel("Device: —  |  Version: —  |  Build: —")
        self.device_lbl.setFont(info_font)
        self.device_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.device_lbl.setStyleSheet("color: #E0E0E0;")

        l_info.addWidget(self.device_lbl)
        root.addWidget(w_info)
        root.addSpacing(10)

        self.btn_style = """
            QPushButton { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #686868, stop:1 #555555); color: white; border: 1px solid #787878; border-radius: 6px; }
            QPushButton:hover { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #757575, stop:1 #626262); border: 1px solid #888888; }
            QPushButton:pressed { background-color: #444444; border: 1px solid #666666; }
        """

        self.btn_font = make_font(FONT_FAMILIES, 13)
        text_font = make_font(FONT_FAMILIES, 12)

        w2 = QWidget()
        w2.setFixedHeight(110)

        btn_l1 = QPushButton("Create Ramdisk", w2)
        btn_l1.setGeometry(110, 20, 180, 24)
        btn_l1.setFont(self.btn_font)
        btn_l1.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_l1.setStyleSheet(self.btn_style)
        btn_l1.clicked.connect(self.act_create_ramdisk)

        icon1 = QLabel(w2)
        icon1.setPixmap(QPixmap(f"{PIC_DIR}/1.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon1.setGeometry(30, 30, 60, 60)
        icon1.raise_()

        text_l1 = QLabel("Download components, decrypt and patch locally to \ncreate a custom ramdisk", w2)
        text_l1.setFont(text_font)
        text_l1.setStyleSheet("color: #E0E0E0;")
        text_l1.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
        text_l1.setWordWrap(True)
        text_l1.setGeometry(110, 48, 180, 60)

        btn_r1 = QPushButton("Boot Ramdisk", w2)
        btn_r1.setGeometry(390, 20, 180, 24)
        btn_r1.setFont(self.btn_font)
        btn_r1.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_r1.setStyleSheet(self.btn_style)
        btn_r1.clicked.connect(self.act_boot_ramdisk)

        icon4 = QLabel(w2)
        icon4.setPixmap(QPixmap(f"{PIC_DIR}/4.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon4.setGeometry(310, 30, 60, 60)
        icon4.raise_()

        text_r1 = QLabel("Set device to pwned DFU mode, \nsend the patched components\nto enter 'Ramdisk mode'.", w2)
        text_r1.setFont(text_font)
        text_r1.setStyleSheet("color: #E0E0E0;")
        text_r1.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
        text_r1.setWordWrap(True)
        text_r1.setGeometry(390, 48, 180, 60)

        root.addWidget(w2)

        # ===== 第二排 =====
        w6 = QWidget()
        w6.setFixedHeight(110)

        btn_l3 = QPushButton("Connect to SSH", w6)
        btn_l3.setGeometry(110, 20, 180, 24)
        btn_l3.setFont(self.btn_font)
        btn_l3.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_l3.setStyleSheet(self.btn_style)
        btn_l3.clicked.connect(self.act_connect_ssh)

        icon3 = QLabel(w6)
        icon3.setPixmap(QPixmap(f"{PIC_DIR}/3.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon3.setGeometry(30, 20, 60, 60)
        icon3.raise_()

        text_l3 = QLabel("Start a new SSH session in a terminal window, then operate inside it.", w6)
        text_l3.setFont(text_font)
        text_l3.setStyleSheet("color: #E0E0E0;")
        text_l3.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
        text_l3.setWordWrap(True)
        text_l3.setGeometry(110, 48, 180, 60)

        btn_r3 = QPushButton("Utilities Panel", w6)
        btn_r3.clicked.connect(self.show_utilities_cb)
        btn_r3.setGeometry(390, 20, 180, 24)
        btn_r3.setFont(self.btn_font)
        btn_r3.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_r3.setStyleSheet(self.btn_style)

        icon6 = QLabel(w6)
        icon6.setPixmap(QPixmap(f"{PIC_DIR}/6.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon6.setGeometry(310, 20, 60, 60)
        icon6.raise_()

        text_r3 = QLabel("Utilities to manipulate the device after booting the ramdisk.", w6)
        text_r3.setFont(text_font)
        text_r3.setStyleSheet("color: #E0E0E0;")
        text_r3.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
        text_r3.setWordWrap(True)
        text_r3.setGeometry(390, 48, 180, 60)

        root.addWidget(w6)

        # ===== 第三排 =====
        w4 = QWidget()
        w4.setFixedHeight(110)

        btn_l2 = QPushButton("Manage Ramdisks", w4)
        btn_l2.setGeometry(110, 20, 180, 24)
        btn_l2.setFont(self.btn_font)
        btn_l2.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_l2.setStyleSheet(self.btn_style)
        btn_l2.clicked.connect(lambda: xdg_open(PATH_SSHRAMDISK))

        icon2 = QLabel(w4)
        icon2.setPixmap(QPixmap(f"{PIC_DIR}/2.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon2.setGeometry(30, 20, 60, 60)
        icon2.raise_()

        text_l2 = QLabel("Manage created custom ramdisks in 'sshramdisk' folder, good for cleaning up caches.", w4)
        text_l2.setFont(text_font)
        text_l2.setStyleSheet("color: #E0E0E0;")
        text_l2.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
        text_l2.setWordWrap(True)
        text_l2.setGeometry(110, 48, 180, 60)

        btn_r2 = QPushButton("Settings", w4)
        btn_r2.clicked.connect(self.show_settings_cb)
        btn_r2.setGeometry(390, 20, 180, 24)
        btn_r2.setFont(self.btn_font)
        btn_r2.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_r2.setStyleSheet(self.btn_style)

        icon5 = QLabel(w4)
        icon5.setPixmap(QPixmap(f"{PIC_DIR}/5.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon5.setGeometry(310, 20, 60, 60)
        icon5.raise_()

        text_r2 = QLabel("Settings to control acts on how to create or boot ramdisks, and more included.", w4)
        text_r2.setFont(text_font)
        text_r2.setStyleSheet("color: #E0E0E0;")
        text_r2.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
        text_r2.setWordWrap(True)
        text_r2.setGeometry(390, 48, 180, 60)

        root.addWidget(w4)

        w7 = QWidget()
        w7.setFixedHeight(190)
        l7 = QVBoxLayout(w7)
        l7.setContentsMargins(0, 0, 0, 40)
        l7.setSpacing(16)
        l7.addStretch()

        self.buttons = []
        btn_texts = [
            ("Check And Install Update", self.act_check_update),
            ("Exit Recovery Mode", lambda: self.run_cmd_cb(f"bash {PATH_MAIN} exitrec")),
            ("Bootloop Rescue (DFU Erase, iOS 9+)", lambda: self.run_cmd_cb(f"bash {PATH_MAIN} erasedfu")),
            ("how can i use this thing", lambda: xdg_open(f"{BASE_DIR}/MANUAL.md"))
        ]

        for text, cmd in btn_texts:
            btn = QPushButton(text, w7)
            btn.setFont(self.btn_font)
            btn.setFixedSize(400, 24)
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.setStyleSheet(self.btn_style)
            btn.clicked.connect(cmd)
            l7.addWidget(btn, 0, Qt.AlignmentFlag.AlignHCenter)
            self.buttons.append(btn)

        self.version = QLabel("v1.0", w7)
        self.version.setFont(sub_font)
        self.version.setStyleSheet("color: #8E8E93;")
        self.version.setGeometry(600 - 40 - 15, 190 - 20 - 15, 40, 20)
        self.version.setAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)

        root.addWidget(w7)

    def act_check_update(self):
        settings = self.get_settings_cb()
        if settings["proxy"]:
            url = "https://gh-proxy.org/raw.githubusercontent.com/noncodeguy/Ramdisque/main/update.sh"
        else:
            url = "https://raw.githubusercontent.com/noncodeguy/Ramdisque/main/update.sh"
        update_cmd = f"curl -fsSL {url} -o /tmp/update.sh && chmod +x /tmp/update.sh && /tmp/update.sh"
        open_terminal(update_cmd)

    def update_device_info(self, device, version, build):
        self.device_lbl.setText(f"Device: {device}  |  Version: {version}  |  Build: {build}")

    def act_connect_ssh(self):
        ssh_cmd = f"bash {PATH_COMMAND} ssh"
        open_terminal(ssh_cmd)

    def act_create_ramdisk(self):
        settings = self.get_settings_cb()
        cmd_action = "make-force" if settings["remake"] else "make"
        params = []
        if settings["boot_after"]: params.append("--boot")
        if settings["kdfu"]: params.append("--kdfu")
        if settings["proxy"]: params.append("--proxy")
        if settings["c8a5"]: params.append("--c8a5")
        args = (" " + " ".join(params)) if params else ""

        if "—" in self.device_lbl.text():
            dialog = CustomInputDialog(
                "Create Ramdisk",
                "No iDevice detected, Is it in recovery/DFU mode?\nPlease specify a system version for creating a ramdisk (e.g. 15.8.8):",
                self
            )
            if dialog.exec() == QDialog.DialogCode.Accepted:
                ver = dialog.get_text()
                if ver == "GiveMeDaEasterEgg676767":
                    self.run_cmd_cb(f"bash {PATH_MAIN} GiveMeDaEasterEgg676767")
                    return
                if ver:
                    self.run_cmd_cb(f"bash {PATH_MAIN} {cmd_action} --version {ver}{args}")
        else:
            self.run_cmd_cb(f"bash {PATH_MAIN} {cmd_action}{args}")

    def act_boot_ramdisk(self):
        settings = self.get_settings_cb()
        pre_checks = []
        if settings["checkkdfu"]: pre_checks.append(f"bash {PATH_MAIN} kdfucheck")
        if settings["c8a5check"]: pre_checks.append(f"bash {PATH_MAIN} c8a5check")
        if settings["u8pwn"]: pre_checks.append(f"bash {PATH_MAIN} liter8check")
        if not settings["skipdfu"]: pre_checks.append(f"bash {PATH_MAIN} dfu")

        params = []
        if settings["kdfu"]: params.append("--kdfu")
        if settings["proxy"]: params.append("--proxy")
        args = (" " + " ".join(params)) if params else ""

        if "—" in self.device_lbl.text():
            dialog = CustomInputDialog(
                "Boot Ramdisk",
                "No iDevice detected, Is it in recovery/DFU mode?\nPlease specify a system version for creating a ramdisk (e.g. 15.8.8):",
                self
            )
            if dialog.exec() == QDialog.DialogCode.Accepted:
                ver = dialog.get_text()
                if ver == "GiveMeDaEasterEgg676767":
                    self.run_cmd_cb(f"bash {PATH_MAIN} GiveMeDaEasterEgg676767")
                    return
                if ver:
                    boot_cmd = f"bash {PATH_MAIN} boot --version {ver}{args}"
                    full_cmd = " && ".join(pre_checks + [boot_cmd])
                    self.run_cmd_cb(full_cmd)
        else:
            boot_cmd = f"bash {PATH_MAIN} boot{args}"
            full_cmd = " && ".join(pre_checks + [boot_cmd])
            self.run_cmd_cb(full_cmd)


# ================= 第二界面 (Utilities Panel) =================
class UtilitiesPage(QWidget):
    def __init__(self, switch_page_callback, run_cmd_cb, get_settings_cb):
        super().__init__()
        self.switch_page_callback = switch_page_callback
        self.run_cmd_cb = run_cmd_cb
        self.get_settings_cb = get_settings_cb

        main_layout = QVBoxLayout(self)
        main_layout.setContentsMargins(12, 12, 12, 12)
        main_layout.setSpacing(10)

        btn_style = """
            QPushButton { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #686868, stop:1 #555555); color: white; border: 1px solid #787878; border-radius: 6px; font-size: 11px;}
            QPushButton:hover { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #757575, stop:1 #626262); border: 1px solid #888888; }
            QPushButton:pressed { background-color: #444444; border: 1px solid #666666; }
        """
        section_font = make_font(FONT_FAMILIES, 12, QFont.Weight.DemiBold)

        def create_section_header(text):
            layout = QHBoxLayout()
            lbl = QLabel(text)
            lbl.setFont(section_font)
            lbl.setStyleSheet("color: #AAAAAA;")
            line = QFrame()
            line.setFrameShape(QFrame.Shape.HLine)
            line.setFrameShadow(QFrame.Shadow.Sunken)
            line.setStyleSheet("color: #444444;")
            layout.addWidget(lbl)
            layout.addWidget(line, 1)
            return layout

        self.actions_data = {
            "Dump SHSH Blobs": {"title": "Dump Onboard SHSH2 Blobs.", "text": "If you're on iOS 16+, please use Legacy-iOS-Kit to dump fully useful blobs via OpenSSH in normal mode, jailbroken.\nIf you're using 32bit devices, same as above.\nYou can continue this operation too, but the blobs will be unusable .raw files.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} dump-blobs"},
            "Reboot": {"title": "Just Reboot.", "text": "Reboot?", "red": False, "cmd": f"bash {PATH_COMMAND} reboot"},
            "Backup Activation": {"title": "Backup Activation Tickets.", "text": "This set of activation will only be usable on this device.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} backup-activation"},
            "Restore Activation": {"title": "Restore Activation Tickets.", "text": "Make sure you're restoring the compatible set of tickets for this device.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} restore-activation"},
            "Dump All Disk Data": {"title": "BOOTLOOP WARNING", "text": "This operation could POTENTIALLY cause a bootloop.\nOnce a bootloop occur, you'll have to use [Bootloop Rescue] for iOS 9+ devices, or restore it if your device is not on iOS 9+.\nIf you wanna backup your device properly, please use either i4Tools/3uTools, iTunes on Windows/legacy macOS or Finder on modern macOS.\n(whispers) maybe the DFU erase might not work too. you'll have to restore it then.\nContinue?", "red": True, "cmd": f"bash {PATH_COMMAND} dump-nand"},
            "Restore All Disk Data": {"title": "BOOTLOOP WARNING", "text": "This operation could POTENTIALLY cause a bootloop.\nOnce a bootloop occur, you'll have to use [Bootloop Rescue] for iOS 9+ devices,\nor restore it if your device is not on iOS 9+.\n(whispers) maybe the DFU erase might not work too. you'll have to restore it then.\nContinue?", "red": True, "cmd": f"bash {PATH_COMMAND} restore-nand"},
            "Dump User Data Partition": {"title": "BOOTLOOP WARNING", "text": "This operation could POTENTIALLY cause a bootloop.\nOnce a bootloop occur, you'll have to use [Bootloop Rescue] for iOS 9+ devices,\nor restore it if your device is not on iOS 9+.\n(whispers) maybe the DFU erase might not work too. you'll have to restore it then.\nContinue?", "red": True, "cmd": f"bash {PATH_COMMAND} dump-disk0s1s1"},
            "Restore User Data Partition": {"title": "BOOTLOOP WARNING", "text": "This operation could POTENTIALLY cause a bootloop.\nOnce a bootloop occur, you'll have to use [Bootloop Rescue] for iOS 9+ devices,\nor restore it if your device is not on iOS 9+.\n(whispers) maybe the DFU erase might not work too. you'll have to restore it then.\nContinue?", "red": True, "cmd": f"bash {PATH_COMMAND} restore-disk0s1s2"},
            "Dump System Partition": {"title": "BOOTLOOP WARNING", "text": "This operation could POTENTIALLY cause a bootloop.\nOnce a bootloop occur, you'll have to use [Bootloop Rescue] for iOS 9+ devices,\nor restore it if your device is not on iOS 9+.\n(whispers) maybe the DFU erase might not work too. you'll have to restore it then.\nContinue?", "red": True, "cmd": f"bash {PATH_COMMAND} dump-disk0s1s2"},
            "Restore System Partition": {"title": "BOOTLOOP WARNING", "text": "This operation could POTENTIALLY cause a bootloop.\nOnce a bootloop occur, you'll have to use [Bootloop Rescue] for iOS 9+ devices,\nor restore it if your device is not on iOS 9+.\n(whispers) maybe the DFU erase might not work too. you'll have to restore it then.\nContinue?", "red": True, "cmd": f"bash {PATH_COMMAND} restore-disk0s1s1"},
            "Brute Force Passcode (iOS 7/8)": {"title": "Brute Force Device Passcode", "text": "This method could only be used on iOS 7/8.\nAnd this method will NOT erase your passcode, but you can have unlimited attempts, while not being locked at the same time.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} brute-force"},
            "Install TrollStore (via Installer)": {"title": "Install TrollStore via trollstoreinstaller binary", "text": "This method is deprecated.\nContinue with the Helper method if you can, as it installs TrollStore itself but not the Helper.\nThis would only install the Helper, You have to install TrollStore manually through it.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} install-trollstore-old"},
            "Install TrollStore (via Helper)": {"title": "Install TrollStore via trollstorehelper", "text": "This would directly install TrollStore via TrollStore.tar, and the tar file requires an extra download.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} install-trollstore"},
            "Disable OTA and Reset": {"title": "Disable OTA Update & Reset", "text": "If you just bypassed the hello screen, this would be useful.\nAnd btw, if you stealed someone's phone, please return it.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} disable-otareset"},
            "Disable OTA": {"title": "Disable OTA Updates", "text": "No more disgusting red dot on your Settings app and Cook (I mean John) might hate you.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} disable-ota"},
            "Disable Reset": {"title": "Disable Device Reset", "text": "You cannot reset the device through Settings, though it could still be able to reset through ramdisk/DFU method.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} disable-reset"},
            "Disable Thermal Monitor": {"title": "Disable thermalmonitord Daemon", "text": "Make your idevice hot as your mom, and get a cooling fan before it smells like burnt toast.\nOh, and you can't revert the changes btw.\nContinue?", "red": True, "cmd": f"bash {PATH_COMMAND} disable-thermalmonitord"},
            "Remove iCloud Account": {"title": "Delete iClound Account", "text": "If your device does NOT have an hidden activation lock, this will remove the iCloud account logged on right now.\nAnd btw, if you stealed someone's phone, please return it.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} remove-icloud"},
            "Skip Setup Steps": {"title": "Skip Setup Steps", "text": "Set everything in default and set lanuguage to English.\nThis option will NOT bypass the Hello screen.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} skip-setup"},
            "Update Device Time": {"title": "Update Device Time", "text": "Update Device Time?", "red": False, "cmd": f"bash {PATH_COMMAND} update-time"},
            "Clear NVRAM": {"title": "Clear NVRAM Arguments", "text": "This will be a great choice if you misclicked the erase option 3 times and still don't want an erase.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} clear-nvram"},
            "Get Device Version": {"title": "Get Device Version", "text": "Why did you put it here? It's so stupid, why people wouldn't know their system version?\nContinue anyway?", "red": False, "cmd": f"bash {PATH_COMMAND} get-version"},
            "Fix SSH Connection": {"title": "Fix SSH Connecting Problems", "text": "If you encounter: \nWARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\nTry this. It would delete the ~/.ssh directory, make sure you backed up your SSH keys.\nThis won't fix the kex_change issue btw, it's the device's problem.\nContinue?", "red": False, "cmd": "rm -vrf ./ssh/known_hosts"},
            "Install Jailbreak (32bit)": {"title": "Install Untethered Jailbreak for 32bit Devices", "text": "This jailbreak will be untethered, but only supports iOS 3.1 - 9.3.4 on 32bit devices (A6 and below).\nIt's basically migrated from Legacy-iOS-Kit, so 99.9% percent is deja vu.\nIf you're using 9.0.x, please STOP. As it may cause BOOTLOOP afterwards.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} jailbreak"},
            "Dump Baseband": {"title": "Dump Baseband Files", "text": "This will dump baseband files from your device, but it's only tested on 32bit devices. Continue at your own risk.\nIt won't cause bootloop anywayy...i think?\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} dump-baseband"},
            "Install Jailbreak (64bit)": {"title": "Install 64bit Jailbreak Bootstrap", "text": "If you're using 64bit devices on iOS 7-9, this option will install untethered jailbreak on your device.\nDo not continue if you're A9 or on 9.3.5(6), as it may cause consequences.\nAnd if you're on iOS 7, proceed to [Install Untether (iOS 7)] next.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} install-bootstrap789"},
            "Install Untether (iOS 7)": {"title": "Untethering Jailbreak on iOS 7", "text": "If you're using an iOS 7 device, this option will install untether files to your device.\nIf not, do NOT continue as it may cause consequences.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} install-untether7"},
            "Install OpenSSH (iOS 10-)": {"title": "Install OpenSSH on iOS 10 And Lower", "text": "If you're on JAILBROKEN iOS 10 and below, this option will install OpenSSH to your device.\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} install-openssh"},
            "Dump SIM Files": {"title": "Dump SIM Files for Your Device", "text": "This option will dump data_ark.plist & activation_record.plist on your device.\nGuaranteed success is for iOS 12-14, however it might work for all versions above iOS 10.3\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} dump-sim"},
            "Restore SIM Files": {"title": "Restore SIM Files for Your Device", "text": "This option will restore data_ark.plist & activation_record.plist on your device.\nGuaranteed success is for iOS 12-14, however it might work for all versions above iOS 10.3\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} restore-sim"},
            "Dump Crash Logs": {"title": "Dump Crash Logs", "text": "This option will dump crash/panic logs from your device.\n It's recommended to do this before doing something that might trigger a bootloop!\nContinue?", "red": False, "cmd": f"bash {PATH_COMMAND} dump-logs"},
            "Erase Setup.app (EXPERIMENTAL)": {"title": "", "text": "text_here", "red": True, "cmd": f"bash {PATH_COMMAND} erase-setup-test-branch"}
        }

        main_layout.addLayout(create_section_header("Data/Disk Management"))
        data_btns = [
            "Dump SHSH Blobs", "Dump Baseband", "Dump All Disk Data",
            "Backup Activation", "Restore Activation", "Restore All Disk Data",
            "Dump User Data Partition", "Restore User Data Partition", "Erase Device (iOS 9+)",
            "Dump System Partition", "Restore System Partition", "Erase Device (iOS 8-)",
            "Dump SIM Files", "Restore SIM Files", "Dump Crash Logs"
        ]
        grid_data = QGridLayout()
        grid_data.setSpacing(6)
        for i, text in enumerate(data_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(22)
            btn.setStyleSheet(btn_style)
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.clicked.connect(lambda checked, t=text: self.on_btn_clicked(t))
            grid_data.addWidget(btn, i // 3, i % 3)
        main_layout.addLayout(grid_data)

        main_layout.addLayout(create_section_header("Installers"))
        install_btns = [
            "Install TrollStore (via Installer)", "Install TrollStore (via Helper)", "Install OpenSSH (iOS 10-)",
            "Install Jailbreak (32bit)", "Install Jailbreak (64bit)", "Install Untether (iOS 7)",
        ]
        grid_install = QGridLayout()
        grid_install.setSpacing(6)
        for i, text in enumerate(install_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(22)
            btn.setStyleSheet(btn_style)
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.clicked.connect(lambda checked, t=text: self.on_btn_clicked(t))
            grid_install.addWidget(btn, i // 3, i % 3)
        main_layout.addLayout(grid_install)

        main_layout.addLayout(create_section_header("Acts Might Be Illegal…"))
        illegal_btns = [
            "Brute Force Passcode (iOS 7/8)", "Erase Setup.app", "Disable Thermal Monitor",
            "Remove iCloud Account", "Skip Setup Steps", "MobileGestalt Bypass"
        ]
        grid_illegal = QGridLayout()
        grid_illegal.setSpacing(6)
        for i, text in enumerate(illegal_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(22)
            btn.setStyleSheet(btn_style)
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.clicked.connect(lambda checked, t=text: self.on_btn_clicked(t))
            grid_illegal.addWidget(btn, i // 3, i % 3)
        main_layout.addLayout(grid_illegal)

        main_layout.addLayout(create_section_header("Miscellaneous"))
        misc_btns = [
            "Reboot", "Disable OTA & Reset", "Disable OTA", "Disable Reset",
            "Update Device Time", "Clear NVRAM", "Get Device Version", "Fix SSH Connection"
        ]
        grid_misc = QGridLayout()
        grid_misc.setSpacing(6)
        for i, text in enumerate(misc_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(22)
            btn.setStyleSheet(btn_style)
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.clicked.connect(lambda checked, t=text: self.on_btn_clicked(t))
            grid_misc.addWidget(btn, i // 4, i % 4)
        main_layout.addLayout(grid_misc)

        main_layout.addLayout(create_section_header("Testing..."))
        test_btn = QPushButton("Erase Setup.app (EXPERIMENTAL)")
        test_btn.setFixedHeight(22)
        test_btn.setStyleSheet(btn_style)
        test_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        test_btn.clicked.connect(lambda checked, t="Erase Setup.app (EXPERIMENTAL)": self.on_btn_clicked(t))
        main_layout.addWidget(test_btn)

        main_layout.addStretch(1)
        back_btn = QPushButton("Back To Main Menu")
        back_btn.setFixedHeight(28)
        back_btn.setStyleSheet(btn_style)
        back_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        back_btn.clicked.connect(self.switch_page_callback)
        main_layout.addWidget(back_btn)

    def on_btn_clicked(self, btn_text):
        settings = self.get_settings_cb()
        proxy_arg = " --proxy" if settings["proxy"] else ""

        if btn_text in ("Install TrollStore (via Installer)", "Install TrollStore (via Helper)"):
            data = self.actions_data.get(btn_text)
            if data and self.show_custom_message(data["title"], data["text"], data["red"]):
                dialog = CustomInputDialog(
                    "TrollStore Helper",
                    "Please specify a system app to replace as Persistence Helper, and leave blank for Tips, e.g. Stocks (First letter is capital letter):",
                    self
                )
                if dialog.exec() == QDialog.DialogCode.Accepted:
                    app = dialog.get_text() or "Tips"
                    if btn_text == "Install TrollStore (via Installer)":
                        self.run_cmd_cb(f"bash {PATH_COMMAND} install-trollstore-old {app}{proxy_arg}")
                    else:
                        self.run_cmd_cb(f"bash {PATH_COMMAND} install-trollstore {app}{proxy_arg}")
            return

        if btn_text == "Erase Device (iOS 9+)":
            if self.show_custom_message("Erase It?", "If you clicked on this button by accident, please select 'No'. If not, click 'Yes'.", False):
                if self.show_custom_message("Please Think Twice.", "This will set an 'oblit-inprogress=5' NVRAM argument for your device.\nYou'll need to click [Reboot] to apply, or [Clear NVRAM] to cancel it. \nIf you erase your device right now, all of your data will be destroyed. It can't be undone.\nContinue?", True):
                    self.run_cmd_cb(f"bash {PATH_COMMAND} reset")
        elif btn_text == "Erase Device (iOS 8-)":
            if self.show_custom_message("Erase It?", "If you clicked on this button by accident, please select 'No'. If not, click 'Yes'.", False):
                if self.show_custom_message("Please Think Twice.", "You'll have to reboot it, enter a wrong passcode couple times to trigger a restore.\nIf you erase your device right now, all of your data will be destroyed. It can't be undone.\nContinue?", True):
                    self.run_cmd_cb(f"bash {PATH_COMMAND} reset78")
        elif btn_text == "Erase Setup.app":
            if self.show_custom_message(
                "Remove Setup.app",
                "This feature is only enabled on iOS 6 - 12.4.4 & 13.0 - 13.2.3.\nAlso on iOS 10+, this device will be ERASED afterwards.\nYou may not use Apple ID and sideloading since your device is still unactivated. It just bypassed the Hello screen.\nIf your device is not supported, STOP. As it would mess around the filesystem and cause BOOTLOOP.\nContinue?",
                True
            ):
                if self.show_custom_message(
                    "Just in case...",
                    "You selected 'Yes' by accident.\nAnd btw, if you stealed someone's phone, please return it.\nContinue?",
                    True
                ):
                    self.run_cmd_cb(f"bash {PATH_COMMAND} erase-setup")
        elif btn_text == "Erase Setup.app (EXPERIMENTAL)":
            if self.show_custom_message("Did you clicked on this by accident?", "Click No if it is, this one is not for kids.", True):
                if self.show_custom_message("SUPER MOTHRFKKING DANGEROUS ACT DETECTED!!!!!", "The original [Erase Setup.app] refuses these versions (12.4.5 - 14.8.1) because this option has 99% of chance to bootloop!\nBackup your data before doing it, BACK IT UP, I'M SERIIIIIOOOOUUUSS!!\nOnce a bootloop occurs, save your device via [Bootloop Rescue] + Your former backup!\nMake sure you're using this device just for testing.\nStill continue?", True):
                    self.run_cmd_cb(f"bash {PATH_COMMAND} erase-setup-test-branch")
        elif btn_text == "MobileGestalt Bypass":
            if self.show_custom_message(
                "Bypass Hello Screen via MobileGestalt Patcher",
                "This option will patch CacheData bitmap block in com.apple.MobileGestalt.plist to fake an activation state, and only supports iOS 15 - 26.1.\nAlso, you'll be unable to use cellular, FaceTime, iCloud and sideload after activating.\nAt last, if you stole someone's phone, please return it.\nContinue?",
                False
            ):
                self.run_cmd_cb(f"bash {PATH_COMMAND} gestalt-bypass")
        else:
            data = self.actions_data.get(btn_text)
            if data:
                if self.show_custom_message(data["title"], data["text"], data["red"]):
                    cmd = data["cmd"]
                    if btn_text in ("Install Jailbreak (32bit)", "Install Jailbreak (64bit)"):
                        cmd += proxy_arg
                    self.run_cmd_cb(cmd)

    def show_custom_message(self, title, text, is_destructive=False):
        dialog = QDialog(self)
        dialog.setWindowTitle("Confirm")
        dialog.setModal(True)
        dialog.setFixedWidth(480)
        dialog.setFixedHeight(250)
        dialog.setSizeGripEnabled(False)
        dialog.setStyleSheet("""
            QDialog {
                background-color: #2C2C2C;
                font-family: "Noto Sans", "DejaVu Sans", "Liberation Sans", Arial;
            }
            QLabel { color: white; }
        """)
        layout = QVBoxLayout(dialog)
        layout.setContentsMargins(30, 30, 30, 24)
        layout.setSpacing(16)

        title_lbl = QLabel(title)
        title_lbl.setStyleSheet("font-size: 15px; font-weight: bold;")
        title_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        title_lbl.setWordWrap(True)

        text_lbl = QLabel(text)
        text_lbl.setStyleSheet("font-size: 12px;")
        text_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        text_lbl.setWordWrap(True)

        btn_layout = QHBoxLayout()
        btn_layout.setSpacing(16)

        no_btn = QPushButton("No")
        no_btn.setFixedHeight(28)
        no_btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        no_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        no_btn.setStyleSheet("""
            QPushButton { background-color: #555555; color: white; border-radius: 6px; font-size: 12px; border: none; }
            QPushButton:hover { background-color: #666666; }
            QPushButton:pressed { background-color: #444444; }
        """)

        yes_btn = QPushButton("Yes")
        yes_btn.setFixedHeight(28)
        yes_btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        yes_btn.setCursor(Qt.CursorShape.PointingHandCursor)

        if is_destructive:
            yes_btn.setStyleSheet("""
                QPushButton { background-color: #FF453A; color: white; border-radius: 6px; font-size: 12px; font-weight: bold; border: none; }
                QPushButton:hover { background-color: #FF5A4F; }
                QPushButton:pressed { background-color: #E0352A; }
            """)
        else:
            yes_btn.setStyleSheet("""
                QPushButton { background-color: #007AFF; color: white; border-radius: 6px; font-size: 12px; border: none; }
                QPushButton:hover { background-color: #1A8AFF; }
                QPushButton:pressed { background-color: #0066CC; }
            """)

        btn_layout.addWidget(no_btn)
        btn_layout.addWidget(yes_btn)

        layout.addWidget(title_lbl)
        layout.addWidget(text_lbl)
        layout.addLayout(btn_layout)

        no_btn.clicked.connect(dialog.reject)
        yes_btn.clicked.connect(dialog.accept)

        return dialog.exec() == QDialog.DialogCode.Accepted


# ================= 第三界面 (Settings) =================
class SettingsPage(QWidget):
    def __init__(self, switch_page_callback):
        super().__init__()
        self.switch_page_callback = switch_page_callback
        self.config_dir = CONFIG_DIR
        os.makedirs(self.config_dir, exist_ok=True)

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        scroll.setStyleSheet("""
            QScrollArea { background: transparent; border: none; }
            QScrollArea > QWidget > QWidget { background: transparent; }
            QScrollBar:vertical {
                border: none;
                background: #1E1E1E;
                width: 12px;
                margin: 0px;
            }
            QScrollBar::handle:vertical {
                background: #444444;
                min-height: 20px;
                border-radius: 6px;
            }
            QScrollBar::handle:vertical:hover { background: #555555; }
            QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {
                border: none;
                background: none;
            }
        """)

        content = QWidget()
        main_layout = QVBoxLayout(content)
        main_layout.setContentsMargins(10, 8, 10, 8)
        main_layout.setSpacing(6)

        btn_style = """
            QPushButton { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #686868, stop:1 #555555); color: white; border: 1px solid #787878; border-radius: 6px; font-size: 11px;}
            QPushButton:hover { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #757575, stop:1 #626262); border: 1px solid #888888; }
            QPushButton:pressed { background-color: #444444; border: 1px solid #666666; }
        """
        section_font = make_font(FONT_FAMILIES, 12, QFont.Weight.DemiBold)

        checkbox_style = """
            QCheckBox { color: #E0E0E0; spacing: 8px; }
            QCheckBox::indicator { width: 14px; height: 14px; }
        """
        checkbox_font = make_font(FONT_FAMILIES, 12)

        def create_section_header(text):
            layout = QHBoxLayout()
            layout.setContentsMargins(0, 6, 0, 0)
            lbl = QLabel(text)
            lbl.setFont(section_font)
            lbl.setStyleSheet("color: #AAAAAA;")
            line = QFrame()
            line.setFrameShape(QFrame.Shape.HLine)
            line.setFrameShadow(QFrame.Shadow.Sunken)
            line.setStyleSheet("color: #444444;")
            layout.addWidget(lbl)
            layout.addWidget(line, 1)
            return layout

        def toggle_config(filename, checked):
            filepath = os.path.join(self.config_dir, filename)
            if checked:
                with open(filepath, 'w'):
                    pass
            else:
                if os.path.exists(filepath):
                    os.remove(filepath)

        def add_checkbox(text, filename):
            chk = QCheckBox(text)
            chk.setStyleSheet(checkbox_style)
            chk.setFont(checkbox_font)
            chk.setCursor(Qt.CursorShape.PointingHandCursor)
            chk.setFixedHeight(22)
            chk.setChecked(os.path.exists(os.path.join(self.config_dir, filename)))
            chk.toggled.connect(lambda checked, fn=filename: toggle_config(fn, checked))
            main_layout.addWidget(chk)
            return chk

        main_layout.addLayout(create_section_header("Create Ramdisk"))
        self.chk_remake = add_checkbox("Forcibly Remake Ramdisk Every Time", "forceremake")
        self.chk_boot_after = add_checkbox("Boot Ramdisk after Successful Build", "buildnboot")

        main_layout.addLayout(create_section_header("Boot Ramdisk"))
        self.chk_checkm8a5 = add_checkbox("Enable checkm8-a5 For A5 Devices ", "checkm8a5")
        self.chk_kdfu = add_checkbox("Use kDFU on 32bit Devices (Default is On For A5(X))", "kdfu")
        self.chk_skipdfu = add_checkbox("Skip DFU Tutorial", "skipdfu")
        self.chk_checkkdfu = add_checkbox("Check kDFU Before Booting Ramdisk", "checkkdfu")
        self.chk_u8 = add_checkbox("Check usbliter8 Pwn State Before Booting Ramdisk", "u8pwn")
        self.chk_c8a5check = add_checkbox("Check checkm8-a5 Pwn State Before Booting Ramdisk", "c8a5check")

        main_layout.addLayout(create_section_header("Miscellaneous"))
        self.chk_github = add_checkbox("Use GitHub Proxy (CN Users Exclusive)", "useproxy")
        self.chk_clear = add_checkbox("Clear Cache On Every Start", "clear")

        main_layout.addLayout(create_section_header("Special Thanks to..."))

        thanks_text = """libimobiledevice — libimobiledevice, libirecovery, iproxy<br>
DeepSeek — dedicated the most script patches and basically 100% frontend code<br>
LukeZGD — basic 32bit ramdisk logic, jailbreak tars, some precomiled binaries<br>
iPh0ne4s/verygenericname — enhanced version of SSHRD_Script<br>
Pa7r0n (Official_I_C_H) — usbliter8 ramdisk (Please support him on Telegram: t.me/Official_I_C_H)<br>
Leeksov — python arm64e patchers<br>
xerub, tihmstar, AldazActivation …. — binaries<br>
hanakim3945 - MobileGestalt bypassing<br>
…and a bunch of people that maybe I didn’t mention. sry"""

        thanks_lbl = QLabel()
        thanks_lbl.setTextFormat(Qt.TextFormat.RichText)
        thanks_lbl.setText(f'<div style="line-height: 150%;">{thanks_text}</div>')
        thanks_lbl.setFont(checkbox_font)
        thanks_lbl.setStyleSheet("color: #E0E0E0;")
        thanks_lbl.setWordWrap(True)
        thanks_lbl.setAlignment(Qt.AlignmentFlag.AlignTop | Qt.AlignmentFlag.AlignLeft)
        main_layout.addWidget(thanks_lbl)
        main_layout.addStretch(1)

        scroll.setWidget(content)
        outer.addWidget(scroll, 1)

        bottom = QWidget()
        bottom_layout = QVBoxLayout(bottom)
        bottom_layout.setContentsMargins(10, 4, 10, 10)
        bottom_layout.setSpacing(0)

        back_btn = QPushButton("Back to Main Menu")
        back_btn.setFixedHeight(28)
        back_btn.setStyleSheet(btn_style)
        back_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        back_btn.clicked.connect(self.switch_page_callback)
        bottom_layout.addWidget(back_btn)

        outer.addWidget(bottom)


# ================= 主窗口(堆叠容器与执行控制) =================
class RamdisqueWindow(QWidget):
    update_ui_device_info = pyqtSignal(str, str, str)

    def __init__(self):
        super().__init__()
        self.setWindowTitle("Ramdisque")
        self.setFixedSize(600, 640)

        self.process = None
        self.running_dialog = None
        self.force_killed = False
        self.sudo_password = None

        self.stacked_widget = QStackedWidget(self)

        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.addWidget(self.stacked_widget)

        self.main_page = MainPage(self.show_utilities, self.show_settings, self.run_command, self.get_settings)
        self.utils_page = UtilitiesPage(self.show_main, self.run_command, self.get_settings)
        self.settings_page = SettingsPage(self.show_main)

        self.stacked_widget.addWidget(self.main_page)
        self.stacked_widget.addWidget(self.utils_page)
        self.stacked_widget.addWidget(self.settings_page)

        self._ensure_sudo_password()

        self._usbmuxd_started = start_usbmuxd()

        self.update_ui_device_info.connect(self.main_page.update_device_info)
        threading.Thread(target=self.device_watcher, daemon=True).start()
        app = QApplication.instance()
        if app is not None:
            app.aboutToQuit.connect(self._cleanup_on_exit)

        if self.settings_page.chk_clear.isChecked():
            env = os.environ.copy()
            env["PATH"] = f"{LINUX_PATH}:{env.get('PATH', '')}"
            if self.sudo_password:
                env["linuxPassword"] = self.sudo_password
            subprocess.Popen(["/bin/bash", PATH_MAIN, "clear"], cwd=BASE_DIR, env=env)

    def _ensure_sudo_password(self):
        global _SUDO_PASSWORD
        base_text = (
            "Ramdisque needs sudo for usbmuxd setup and ramdisk operations.\n"
            "Please enter your sudo password. It will be stored in\n"
            f"{_password_file()} (permission 600) for future runs.\n"
            "Leave blank and press Cancel to quit.\n"
            "To modify your password, edit ramdisquedata/.appconfig/linuxPassword\n"
            "Also, NO personal data will be uploaded. Telemetry? I'm too lazy to write that."
        )

        pwd = _load_password()
        if pwd:
            res = validate_sudo_password(pwd)
            if res is True:
                self.sudo_password = pwd
                _SUDO_PASSWORD = pwd
                print("[Ramdisque] sudo password loaded and verified")
                return
            if res is None:
                self.sudo_password = pwd
                _SUDO_PASSWORD = pwd
                print("[Ramdisque] sudo password loaded (validation skipped)")
                return
            print("[Ramdisque] stored sudo password is wrong, asking again")

        error_msg = ""
        while True:
            dlg = CustomInputDialog(
                "Sudo Password Required",
                base_text + (f"\n\n{error_msg}" if error_msg else ""),
                None,
                password_mode=True,
                ok_text="Continue",
            )
            if dlg.exec() != QDialog.DialogCode.Accepted:
                print("[Ramdisque] No sudo password provided, exiting.")
                sys.exit(0)
            pwd = dlg.get_text()
            if not pwd:
                error_msg = "Password cannot be empty."
                continue
            res = validate_sudo_password(pwd)
            if res is False:
                error_msg = "Wrong password, please try again."
                continue
            self.sudo_password = pwd
            _SUDO_PASSWORD = pwd
            _save_password(pwd)
            print("[Ramdisque] sudo password saved")
            return

    def _cleanup_on_exit(self):
        if getattr(self, "_usbmuxd_started", False):
            self._usbmuxd_started = False
            stop_usbmuxd()

    def closeEvent(self, event):
        self._cleanup_on_exit()
        super().closeEvent(event)

    def get_settings(self):
        return {
            "remake": self.settings_page.chk_remake.isChecked(),
            "boot_after": self.settings_page.chk_boot_after.isChecked(),
            "kdfu": self.settings_page.chk_kdfu.isChecked(),
            "proxy": self.settings_page.chk_github.isChecked(),
            "c8a5": self.settings_page.chk_checkm8a5.isChecked(),
            "skipdfu": self.settings_page.chk_skipdfu.isChecked(),
            "checkkdfu": self.settings_page.chk_checkkdfu.isChecked(),
            "u8pwn": self.settings_page.chk_u8.isChecked(),
            "c8a5check": self.settings_page.chk_c8a5check.isChecked()
        }

    def run_command(self, cmd):
        print(f"[CMD] run_command: {cmd}")
        print(f"[CMD] BASE_DIR={BASE_DIR} exists={os.path.isdir(BASE_DIR)}")
        print(f"[CMD] bash={shutil.which('bash') or '/bin/bash'}")

        if self.process and self.process.state() == QProcess.ProcessState.Running:
            print("[CMD] Another process is still running, ignoring")
            return

        self.force_killed = False
        self.process = QProcess(self)

        env = QProcessEnvironment.systemEnvironment()
        env.insert("PATH", f"{LINUX_PATH}:{os.environ.get('PATH', '')}")
        env.insert("TERM", "xterm-256color")
        env.insert("COLUMNS", "80")
        env.insert("LINES", "24")
        if self.sudo_password:
            env.insert("linuxPassword", self.sudo_password)
        self.process.setProcessEnvironment(env)
        self.process.setWorkingDirectory(BASE_DIR)
        self.process.setProcessChannelMode(QProcess.ProcessChannelMode.MergedChannels)
        self.process.setStandardInputFile("/dev/null")

        bash_path = shutil.which("bash") or "/bin/bash"

        self.process.started.connect(lambda: print("[CMD] QProcess started"))
        self.process.errorOccurred.connect(lambda e: print(f"[CMD] QProcess error: {e}"))
        self.process.finished.connect(
            lambda code, status: print(f"[CMD] QProcess finished: code={code} status={status}")
        )

        self.process.readyReadStandardOutput.connect(self.handle_process_output)
        self.process.finished.connect(self.on_process_finished)
        self.process.errorOccurred.connect(self.on_process_error)
        self.process.errorOccurred.connect(self.on_process_finished)

        self.running_dialog = RunningDialog(self)
        self.running_dialog.exit_requested.connect(self.stop_task)
        self.running_dialog.show()

        self.process.start(bash_path, ["-c", cmd])
        print(f"[CMD] after start, state={self.process.state()}")

    def handle_process_output(self):
        if self.process:
            data = self.process.readAllStandardOutput().data().decode('utf-8', errors='ignore')
            if data:
                print(data, end='', flush=True)
            if self.running_dialog:
                self.running_dialog.append_log(data)

    def on_process_error(self, err):
        print(f"[CMD] QProcess error: {err}")
        if self.running_dialog:
            self.running_dialog.append_log(f"\n[QProcess error] {err}\n")

    def on_process_finished(self, *args):
        if self.process:
            self.process.deleteLater()
            self.process = None

        if self.running_dialog:
            if self.force_killed:
                self.running_dialog.close()
                self.running_dialog = None
            else:
                self.running_dialog.set_done_state()

    def stop_task(self):
        if self.running_dialog and self.running_dialog.is_done:
            self.running_dialog.close()
            self.running_dialog = None
            return

        if dark_question(self, "Quit Task", "Do you want to quit current task?"):
            self.force_killed = True
            if self.process and self.process.state() == QProcess.ProcessState.Running:
                self.process.kill()
                self.process.waitForFinished(1000)
            self.on_process_finished()

    def device_watcher(self):
        id_tool = _find_idevice_tool("idevice_id")
        info_tool = _find_idevice_tool("ideviceinfo")

        if not info_tool:
            print("[Device Watcher] ideviceinfo not found.")
            print("[Device Watcher] And make sure usbmuxd is running (plug in a device to trigger udev).")
            self.update_ui_device_info.emit("—", "—", "—")
            return

        extra_lib = _linux_extra_lib_path()
        last_udid = None
        consecutive_timeouts = 0

        while True:
            try:
                env = os.environ.copy()
                if extra_lib:
                    env["LD_LIBRARY_PATH"] = f"{extra_lib}:{env.get('LD_LIBRARY_PATH', '')}"

                udid = None
                if id_tool:
                    try:
                        udid_out = subprocess.check_output(
                            [id_tool, "-l"], text=True, timeout=2, env=env,
                            stderr=subprocess.STDOUT
                        ).strip()
                    except subprocess.CalledProcessError:
                        udid_out = ""
                    if udid_out:
                        udid = udid_out.splitlines()[0].strip()

                if not udid and not id_tool:
                    try:
                        out = subprocess.check_output(
                            [info_tool], text=True, timeout=5, env=env,
                            stderr=subprocess.STDOUT
                        )
                    except subprocess.CalledProcessError:
                        out = None
                    if out:
                        udid = "__present__"

                if not udid:
                    if last_udid is not None:
                        self.update_ui_device_info.emit("—", "—", "—")
                        last_udid = None
                    consecutive_timeouts = 0
                    time.sleep(2)
                    continue

                if udid == last_udid:
                    consecutive_timeouts = 0
                    time.sleep(2)
                    continue

                info_cmd = [info_tool]
                if udid and udid != "__present__":
                    info_cmd += ["-u", udid]
                try:
                    out = subprocess.check_output(
                        info_cmd, text=True, timeout=5, env=env,
                        stderr=subprocess.STDOUT
                    )
                except subprocess.CalledProcessError as e:
                    print(f"[Device Watcher] ideviceinfo failed: {e.output}")
                    time.sleep(2)
                    continue

                def grab(key):
                    m = re.search(rf"^{key}:\s*(.+)$", out, re.MULTILINE)
                    return m.group(1).strip() if m else "-"

                device = grab("ProductType")
                version = grab("ProductVersion")
                build = grab("BuildVersion")
                self.update_ui_device_info.emit(device, version, build)
                last_udid = udid
                consecutive_timeouts = 0

            except subprocess.TimeoutExpired as e:
                print(f"[Device Watcher] Timeout: {e}")
                consecutive_timeouts += 1
                if consecutive_timeouts >= 2:
                    print("[Device Watcher] Restarting usbmuxd...")
                    start_usbmuxd()
                    consecutive_timeouts = 0
                if last_udid is not None:
                    self.update_ui_device_info.emit("—", "—", "—")
                    last_udid = None
            except Exception as e:
                print(f"[Device Watcher] Error: {e}")
                if last_udid is not None:
                    self.update_ui_device_info.emit("—", "—", "—")
                    last_udid = None
            time.sleep(2)

    def show_utilities(self):
        self.stacked_widget.setCurrentIndex(1)

    def show_settings(self):
        self.stacked_widget.setCurrentIndex(2)

    def show_main(self):
        self.stacked_widget.setCurrentIndex(0)


def _diag_paths():
    print(f"[Ramdisque] APP_DIR = {APP_DIR}")
    print(f"[Ramdisque] ROOT_DIR = {ROOT_DIR}")
    print(f"[Ramdisque] BASE_DIR = {BASE_DIR}")
    print(f"[Ramdisque] PIC_DIR = {PIC_DIR}")
    print(f"[Ramdisque] password file = {_password_file()} exists={os.path.isfile(_password_file())}")
    for i in range(1, 7):
        p = os.path.join(PIC_DIR, f"{i}.png")
        if os.path.isfile(p):
            try:
                print(f"[Ramdisque] icon {i}: {p}  OK ({os.path.getsize(p)} bytes)")
            except OSError as e:
                print(f"[Ramdisque] icon {i}: {p}  stat failed: {e}")
        else:
            print(f"[Ramdisque] icon {i}: {p}  MISSING")


def main():
    app = QApplication(sys.argv)
    app.setStyle("Fusion")
    app.setFont(make_font(FONT_FAMILIES, 13))
    fm = QFontInfo(app.font())
    print(f"[Ramdisque] global font: {fm.family()} {fm.pixelSize()}px")
    _diag_paths()
    w = RamdisqueWindow()
    w.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()