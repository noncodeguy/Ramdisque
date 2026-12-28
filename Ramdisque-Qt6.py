import sys
import os
import re
import time
import subprocess
import threading
from PyQt6.QtWidgets import (
    QApplication, QWidget, QVBoxLayout, QHBoxLayout, QGridLayout, QMessageBox, QDialog,
    QLabel, QPushButton, QStackedWidget, QFrame, QSizePolicy, QCheckBox, QTextEdit, QLineEdit
)
from PyQt6.QtGui import QFont, QPixmap, QFontMetrics, QTextCursor, QColor, QTextCharFormat
from PyQt6.QtCore import Qt, pyqtSignal, QProcess, QProcessEnvironment

# ================= 路径常量定义 (macOS) =================
# If you're a developer and you're gonna test the scripts, set this to 1
# If you wanna create your own distribution package and stuff the compiled binary inside the app for end users, set this to 0
# this will control how this script recognizes the file tree
# set to 1 - icons in ./icons, scripts/bins/resources in ./bin ./resources ./*.sh
# set to 0 - icons in /.app/C/Resources/icons, scripts/bins/resources in /.app/C/Ramdisk/bin /.app/C/Ramdisk/resources /.app/C/Ramdisk/*.sh
# make sure to set as 0 when compile, you definitely don't wanna see no such file or directory!
isInDevelopmentMode = 0

DIR = os.path.dirname(os.path.abspath(__file__))
IS_FROZEN = getattr(sys, "frozen", False)


def _resolve_macos_paths():
    if isInDevelopmentMode == 1:
        base_dir = DIR
        # 让 f"{PIC_DIR}/icons/1.png" 成立
        pic_dir = DIR
        if not os.path.isdir(os.path.join(pic_dir, "icons")):
            alt = os.path.join(pic_dir, "icon")
            if os.path.isdir(alt):
                pic_dir = DIR  # 仍保留父目录语义，后续可自行换名
        return base_dir, pic_dir

    # 打包模式
    if IS_FROZEN:
        exe_dir = os.path.dirname(os.path.abspath(sys.executable))  # Contents/MacOS
        contents_dir = os.path.dirname(exe_dir)                     # Contents
    else:
        # 非 frozen 但 isInDevelopmentMode=0：尝试脚本同级 Contents
        candidate = os.path.join(DIR, "Contents")
        contents_dir = candidate if os.path.isdir(candidate) else DIR

    base_dir = os.path.join(contents_dir, "Ramdisk")
    pic_dir = os.path.join(contents_dir, "Resources/icons")
    return base_dir, pic_dir


BASE_DIR, PIC_DIR = _resolve_macos_paths()

print(f"[Ramdisque] BASE_DIR = {BASE_DIR}")
print(f"[Ramdisque] PIC_DIR  = {PIC_DIR}")
print(f"[Ramdisque] isInDevelopmentMode = {isInDevelopmentMode}")

PATH_COMMAND = f"{BASE_DIR}/sshcommand.sh"
PATH_SSHRAMDISK = f"{BASE_DIR}/sshramdisk"
PATH_MAIN = f"{BASE_DIR}/main.sh"

MACOS_BIN_DIR = f"{BASE_DIR}/bin/Darwin"


def _chmod_scripts():
    candidates = [
        f"{BASE_DIR}/main.sh",
        f"{BASE_DIR}/sshrd64.sh",
        f"{BASE_DIR}/sshrd32.sh",
        f"{BASE_DIR}/sshrd64e.sh",
        f"{BASE_DIR}/sshcommand.sh",
        f"{BASE_DIR}/sshcommande.sh",
    ]
    for p in candidates:
        if os.path.isfile(p):
            try:
                os.chmod(p, os.stat(p).st_mode | 0o111)
            except OSError:
                pass
    if os.path.isdir(MACOS_BIN_DIR):
        for f in os.listdir(MACOS_BIN_DIR):
            p = os.path.join(MACOS_BIN_DIR, f)
            if os.path.isfile(p):
                try:
                    os.chmod(p, os.stat(p).st_mode | 0o111)
                except OSError:
                    pass


_chmod_scripts()

def _find_idevice_tool(name):
    # 1. 首选 bin/Darwin/
    bundled = os.path.join(MACOS_BIN_DIR, name)
    if os.path.isfile(bundled) and os.access(bundled, os.X_OK):
        return bundled

    # 2. 兼容旧位置 bin/
    legacy = os.path.join(BASE_DIR, "bin", name)
    if os.path.isfile(legacy) and os.access(legacy, os.X_OK):
        return legacy

    # 3. Homebrew / 系统 PATH
    for p in (
        f"/opt/homebrew/bin/{name}",
        f"/usr/local/bin/{name}",
    ):
        if os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    return shutil.which(name)

# ================= 自定义输入弹窗 =================
class CustomInputDialog(QDialog):
    def __init__(self, title, text, parent=None):
        super().__init__(parent)
        self.setWindowTitle(title)
        self.setModal(True)
        self.setFixedWidth(450)
        self.setFixedHeight(220)
        self.setSizeGripEnabled(False)

        self.setStyleSheet("""
            QDialog { 
                background-color: #2C2C2C; 
                font-family: "SF Pro", "SF Pro Display", "Helvetica Neue", "Arial";
            }
            QLabel { 
                color: white; 
            }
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
                font-family: "SF Mono", "Consolas", monospace;
                font-size: 13px;
            }
            QLineEdit:focus { border: 1px solid #007AFF; }
        """)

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

        ok_btn = QPushButton("OK")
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

        self.log_font = QFont("SF Mono", 10)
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
        title_font = QFont("SF Pro", 20, QFont.Weight.Bold)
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
            QScrollBar::handle:vertical:hover {
                background: #555555;
            }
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
                        color_idx = int(c) - 30
                        fmt.setForeground(self.get_ansi_color(color_idx))
                        i += 1
                    elif c.isdigit() and int(c) in range(90, 98):
                        color_idx = int(c) - 90 + 8
                        fmt.setForeground(self.get_ansi_color(color_idx))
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

        title_font = QFont()
        title_font.setFamilies(["SF Pro", "SF Pro Display", ".AppleSystemUIFont", "Helvetica Neue", "Segoe UI", "Arial"])
        title_font.setPointSize(24)
        self.title = QLabel("Ramdisque")
        self.title.setFont(title_font)
        self.title.setAlignment(Qt.AlignmentFlag.AlignHCenter)

        sub_font = QFont()
        sub_font.setFamilies(["SF Mono", "SFMono-Regular", "Menlo", "Consolas", "Courier New"])
        sub_font.setPointSize(12)
        sub_font.setWeight(QFont.Weight.Light)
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

        info_font = QFont()
        info_font.setFamilies(["SF Pro", "SF Pro Display", ".AppleSystemUIFont", "Helvetica Neue", "Segoe UI", "Arial"])
        info_font.setPointSize(14)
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

        self.btn_font = QFont()
        self.btn_font.setFamilies(["SF Pro", "SF Pro Display", ".AppleSystemUIFont", "Helvetica Neue", "Segoe UI", "Arial"])
        self.btn_font.setPointSize(12)

        text_font = QFont()
        text_font.setFamilies(["SF Pro", "SF Pro Display", ".AppleSystemUIFont", "Helvetica Neue", "Segoe UI", "Arial"])
        text_font.setPointSize(11)

        w2 = QWidget()
        w2.setFixedHeight(110)

        btn_l1 = QPushButton("Create Ramdisk", w2)
        btn_l1.setGeometry(110, 20, 180, 24)
        btn_l1.setFont(self.btn_font)
        btn_l1.setCursor(Qt.CursorShape.PointingHandCursor)
        btn_l1.setStyleSheet(self.btn_style)
        btn_l1.clicked.connect(self.act_create_ramdisk)

        icon1 = QLabel(w2)
        icon1.setPixmap(QPixmap(f"{PIC_DIR}/icons/1.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon1.setGeometry(30, 30, 60, 60)
        icon1.raise_()

        text_l1 = QLabel("Download firmware components, \ndecrypt and patch locally to \ncreate a custom ramdisk", w2)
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
        icon4.setPixmap(QPixmap(f"{PIC_DIR}/icons/4.png").scaled(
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
        icon3.setPixmap(QPixmap(f"{PIC_DIR}/icons/3.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon3.setGeometry(30, 20, 60, 60)
        icon3.raise_()

        text_l3 = QLabel("Start a new SSH session in a terminal window, then operate inside it", w6)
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
        icon6.setPixmap(QPixmap(f"{PIC_DIR}/icons/6.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon6.setGeometry(310, 20, 60, 60)
        icon6.raise_()

        text_r3 = QLabel("Utilities to manipulate the device \nafter booting the ramdisk.", w6)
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
        btn_l2.clicked.connect(lambda: subprocess.Popen(["open", PATH_SSHRAMDISK]))

        icon2 = QLabel(w4)
        icon2.setPixmap(QPixmap(f"{PIC_DIR}/icons/2.png").scaled(
            60, 60, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        icon2.setGeometry(30, 20, 60, 60)
        icon2.raise_()

        text_l2 = QLabel("Manage created custom ramdisks\nin 'sshramdisk' folder, good for\ncleaning up caches.", w4)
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
        icon5.setPixmap(QPixmap(f"{PIC_DIR}/icons/5.png").scaled(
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
            ("how can i use this thing", lambda: subprocess.Popen(["open", f"{BASE_DIR}/MANUAL.md"]))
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

        try:
            subprocess.run([
                "osascript",
                "-e", f'tell application "Terminal" to do script "{update_cmd}"',
                "-e", 'tell application "Terminal" to activate'
            ], check=True)
        except Exception as e:
            print("Failed to open Terminal.app:", e)

    def update_device_info(self, device, version, build):
        self.device_lbl.setText(f"Device: {device}  |  Version: {version}  |  Build: {build}")

    def act_connect_ssh(self):
        ssh_cmd = f"bash {PATH_COMMAND} ssh"
        try:
            subprocess.run([
                "osascript",
                "-e", f'tell application "Terminal" to do script "{ssh_cmd}"',
                "-e", 'tell application "Terminal" to activate'
            ], check=True)
        except Exception as e:
            print("Failed to open Terminal.app:", e)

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
        main_layout.setContentsMargins(20, 20, 20, 20)
        main_layout.setSpacing(15)

        btn_style = """
            QPushButton { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #686868, stop:1 #555555); color: white; border: 1px solid #787878; border-radius: 6px; font-size: 11px;}
            QPushButton:hover { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #757575, stop:1 #626262); border: 1px solid #888888; }
            QPushButton:pressed { background-color: #444444; border: 1px solid #666666; }
        """
        section_font = QFont()
        section_font.setFamilies(["SF Pro", "SF Pro Display", ".AppleSystemUIFont"])
        section_font.setPointSize(11)
        section_font.setWeight(QFont.Weight.DemiBold)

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
        grid_data.setSpacing(8)
        for i, text in enumerate(data_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(24)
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
        grid_install.setSpacing(8)
        for i, text in enumerate(install_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(24)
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
        grid_illegal.setSpacing(8)
        for i, text in enumerate(illegal_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(24)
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
        grid_misc.setSpacing(8)
        for i, text in enumerate(misc_btns):
            btn = QPushButton(text)
            btn.setFixedHeight(24)
            btn.setStyleSheet(btn_style)
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.clicked.connect(lambda checked, t=text: self.on_btn_clicked(t))
            grid_misc.addWidget(btn, i // 4, i % 4)
        main_layout.addLayout(grid_misc)

        main_layout.addLayout(create_section_header("Testing..."))
        test_btn = QPushButton("Erase Setup.app (EXPERIMENTAL)")
        test_btn.setFixedHeight(24)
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
                    app = dialog.get_text()
                    if not app:
                        app = "Tips"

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
                font-family: "SF Pro", "SF Pro Display", "Helvetica Neue", "Arial";
            }
            QLabel { 
                color: white; 
            }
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

        reply = dialog.exec()
        return reply == QDialog.DialogCode.Accepted


# ================= 第三界面 (Settings) =================
class SettingsPage(QWidget):
    def __init__(self, switch_page_callback):
        super().__init__()
        self.switch_page_callback = switch_page_callback
        self.config_dir = os.path.join(BASE_DIR, ".appconfig")
        os.makedirs(self.config_dir, exist_ok=True)

        main_layout = QVBoxLayout(self)
        main_layout.setContentsMargins(10, 10, 10, 10)
        main_layout.setSpacing(15)

        btn_style = """
            QPushButton { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #686868, stop:1 #555555); color: white; border: 1px solid #787878; border-radius: 6px; font-size: 11px;}
            QPushButton:hover { background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1, stop:0 #757575, stop:1 #626262); border: 1px solid #888888; }
            QPushButton:pressed { background-color: #444444; border: 1px solid #666666; }
        """
        section_font = QFont()
        section_font.setFamilies(["SF Pro", "SF Pro Display", ".AppleSystemUIFont"])
        section_font.setPointSize(11)
        section_font.setWeight(QFont.Weight.DemiBold)

        checkbox_style = """
            QCheckBox { color: #E0E0E0; spacing: 8px; }
            QCheckBox::indicator { width: 14px; height: 14px; }
        """

        checkbox_font = QFont()
        checkbox_font.setFamilies(["SF Pro", "SF Pro Display", ".AppleSystemUIFont", "Helvetica Neue", "Arial"])
        checkbox_font.setPointSize(12)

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

        def toggle_config(filename, checked):
            filepath = os.path.join(self.config_dir, filename)
            if checked:
                with open(filepath, 'w') as f:
                    pass
            else:
                if os.path.exists(filepath):
                    os.remove(filepath)

        main_layout.addLayout(create_section_header("Create Ramdisk"))

        self.chk_remake = QCheckBox("Forcibly Remake Ramdisk Every Time")
        self.chk_remake.setStyleSheet(checkbox_style)
        self.chk_remake.setFont(checkbox_font)
        self.chk_remake.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_remake.setChecked(os.path.exists(os.path.join(self.config_dir, "forceremake")))
        self.chk_remake.toggled.connect(lambda checked: toggle_config("forceremake", checked))
        main_layout.addWidget(self.chk_remake)

        self.chk_boot_after = QCheckBox("Boot Ramdisk after Successful Build")
        self.chk_boot_after.setStyleSheet(checkbox_style)
        self.chk_boot_after.setFont(checkbox_font)
        self.chk_boot_after.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_boot_after.setChecked(os.path.exists(os.path.join(self.config_dir, "buildnboot")))
        self.chk_boot_after.toggled.connect(lambda checked: toggle_config("buildnboot", checked))
        main_layout.addWidget(self.chk_boot_after)

        main_layout.addLayout(create_section_header("Boot Ramdisk"))

        self.chk_checkm8a5 = QCheckBox("Enable checkm8-a5 For A5 Devices ")
        self.chk_checkm8a5.setStyleSheet(checkbox_style)
        self.chk_checkm8a5.setFont(checkbox_font)
        self.chk_checkm8a5.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_checkm8a5.setChecked(os.path.exists(os.path.join(self.config_dir, "checkm8a5")))
        self.chk_checkm8a5.toggled.connect(lambda checked: toggle_config("checkm8a5", checked))
        main_layout.addWidget(self.chk_checkm8a5)

        self.chk_kdfu = QCheckBox("Use kDFU on 32bit Devices (Default is On For A5(X))")
        self.chk_kdfu.setStyleSheet(checkbox_style)
        self.chk_kdfu.setFont(checkbox_font)
        self.chk_kdfu.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_kdfu.setChecked(os.path.exists(os.path.join(self.config_dir, "kdfu")))
        self.chk_kdfu.toggled.connect(lambda checked: toggle_config("kdfu", checked))
        main_layout.addWidget(self.chk_kdfu)

        self.chk_skipdfu = QCheckBox("Skip DFU Tutorial")
        self.chk_skipdfu.setStyleSheet(checkbox_style)
        self.chk_skipdfu.setFont(checkbox_font)
        self.chk_skipdfu.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_skipdfu.setChecked(os.path.exists(os.path.join(self.config_dir, "skipdfu")))
        self.chk_skipdfu.toggled.connect(lambda checked: toggle_config("skipdfu", checked))
        main_layout.addWidget(self.chk_skipdfu)

        self.chk_checkkdfu = QCheckBox("Check kDFU Before Booting Ramdisk")
        self.chk_checkkdfu.setStyleSheet(checkbox_style)
        self.chk_checkkdfu.setFont(checkbox_font)
        self.chk_checkkdfu.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_checkkdfu.setChecked(os.path.exists(os.path.join(self.config_dir, "checkkdfu")))
        self.chk_checkkdfu.toggled.connect(lambda checked: toggle_config("checkkdfu", checked))
        main_layout.addWidget(self.chk_checkkdfu)

        self.chk_u8 = QCheckBox("Check usbliter8 Pwn State Before Booting Ramdisk")
        self.chk_u8.setStyleSheet(checkbox_style)
        self.chk_u8.setFont(checkbox_font)
        self.chk_u8.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_u8.setChecked(os.path.exists(os.path.join(self.config_dir, "u8pwn")))
        self.chk_u8.toggled.connect(lambda checked: toggle_config("u8pwn", checked))
        main_layout.addWidget(self.chk_u8)

        self.chk_c8a5check = QCheckBox("Check checkm8-a5 Pwn State Before Booting Ramdisk")
        self.chk_c8a5check.setStyleSheet(checkbox_style)
        self.chk_c8a5check.setFont(checkbox_font)
        self.chk_c8a5check.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_c8a5check.setChecked(os.path.exists(os.path.join(self.config_dir, "c8a5check")))
        self.chk_c8a5check.toggled.connect(lambda checked: toggle_config("c8a5check", checked))
        main_layout.addWidget(self.chk_c8a5check)

        main_layout.addLayout(create_section_header("Miscellaneous"))

        self.chk_github = QCheckBox("Use GitHub Proxy (CN Users Exclusive)")
        self.chk_github.setStyleSheet(checkbox_style)
        self.chk_github.setFont(checkbox_font)
        self.chk_github.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_github.setChecked(os.path.exists(os.path.join(self.config_dir, "useproxy")))
        self.chk_github.toggled.connect(lambda checked: toggle_config("useproxy", checked))
        main_layout.addWidget(self.chk_github)

        self.chk_clear = QCheckBox("Clear Cache On Every Start")
        self.chk_clear.setStyleSheet(checkbox_style)
        self.chk_clear.setFont(checkbox_font)
        self.chk_clear.setCursor(Qt.CursorShape.PointingHandCursor)
        self.chk_clear.setChecked(os.path.exists(os.path.join(self.config_dir, "clear")))
        self.chk_clear.toggled.connect(lambda checked: toggle_config("clear", checked))
        main_layout.addWidget(self.chk_clear)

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

        back_btn = QPushButton("Back to Main Menu")
        back_btn.setFixedHeight(28)
        back_btn.setStyleSheet(btn_style)
        back_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        back_btn.clicked.connect(self.switch_page_callback)
        main_layout.addWidget(back_btn)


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

        self.update_ui_device_info.connect(self.main_page.update_device_info)
        threading.Thread(target=self.device_watcher, daemon=True).start()

        # ===== Clear Cache On Every Start =====
        if self.settings_page.chk_clear.isChecked():
            env = os.environ.copy()
            env["PATH"] = f"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:{env.get('PATH', '')}"
            subprocess.Popen(["/bin/bash", PATH_MAIN, "clear"], cwd=BASE_DIR, env=env)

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
        if self.process and self.process.state() == QProcess.ProcessState.Running:
            return

        self.force_killed = False
        self.process = QProcess(self)

        env = QProcessEnvironment.systemEnvironment()
        env.insert("PATH", f"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:{os.environ.get('PATH', '')}")
        env.insert("TERM", "xterm-256color")
        self.process.setProcessEnvironment(env)
        self.process.setWorkingDirectory(BASE_DIR)
        self.process.setProcessChannelMode(QProcess.ProcessChannelMode.MergedChannels)

        self.process.readyReadStandardOutput.connect(self.handle_process_output)
        self.process.finished.connect(self.on_process_finished)
        self.process.errorOccurred.connect(self.on_process_error)
        self.process.errorOccurred.connect(self.on_process_finished)

        self.running_dialog = RunningDialog(self)
        self.running_dialog.exit_requested.connect(self.stop_task)
        self.running_dialog.show()

        self.process.start("/bin/bash", ["-c", cmd])

    def handle_process_output(self):
        if self.process:
            data = self.process.readAllStandardOutput().data().decode('utf-8', errors='ignore')
            print(data, end='')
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

        reply = QMessageBox.question(
            self,
            "Quit Task",
            "Do you want to quit current task?",
            QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No,
            QMessageBox.StandardButton.No
        )
        if reply == QMessageBox.StandardButton.Yes:
            self.force_killed = True
            if self.process and self.process.state() == QProcess.ProcessState.Running:
                self.process.kill()
                self.process.waitForFinished(1000)
            self.on_process_finished()

    def device_watcher(self):
        last_udid = None
        while True:
            try:
                idevice_id_cmd = _find_idevice_tool("idevice_id")
                ideviceinfo_cmd = _find_idevice_tool("ideviceinfo")

                if not idevice_id_cmd or not ideviceinfo_cmd:
                    print("[Device Watcher] idevice_id/ideviceinfo not found "
                          "(expected under bin/Darwin or PATH)")
                    self.update_ui_device_info.emit("—", "—", "—")
                    time.sleep(5)
                    continue

                env = os.environ.copy()
                lib_dirs = [
                    f"{MACOS_BIN_DIR}/lib",
                    MACOS_BIN_DIR,
                    f"{BASE_DIR}/lib",
                    f"{BASE_DIR}/bin",
                ]
                lib_path = ":".join(d for d in lib_dirs if os.path.isdir(d))
                if lib_path:
                    if "DYLD_LIBRARY_PATH" in env:
                        env["DYLD_LIBRARY_PATH"] = f"{lib_path}:{env['DYLD_LIBRARY_PATH']}"
                    else:
                        env["DYLD_LIBRARY_PATH"] = lib_path

                udid_out = subprocess.check_output(
                    [idevice_id_cmd, "-l"], text=True, timeout=2, env=env, stderr=subprocess.STDOUT
                ).strip()
                if udid_out:
                    if udid_out != last_udid:
                        out = subprocess.check_output(
                            [ideviceinfo_cmd], text=True, timeout=5, env=env, stderr=subprocess.STDOUT
                        )

                        def grab(key):
                            m = re.search(rf"^{key}:\s*(.+)$", out, re.MULTILINE)
                            return m.group(1).strip() if m else "-"

                        device = grab("ProductType")
                        version = grab("ProductVersion")
                        build = grab("BuildVersion")

                        self.update_ui_device_info.emit(device, version, build)
                        last_udid = udid_out
                else:
                    if last_udid is not None:
                        self.update_ui_device_info.emit("—", "—", "—")
                        last_udid = None
            except subprocess.CalledProcessError as e:
                print(f"[Device Watcher] Subprocess error: {e.output}")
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


def main():
    app = QApplication(sys.argv)
    w = RamdisqueWindow()
    w.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()