"""Open a VMF in Hammer, run "Check for Problems", and report what it found.

Drives the Source 1 editor of a CSSO install through Win32 messages instead of
screen clicks, so it needs no focus and no mouse:

  1. Writes win64/GameConfig.txt with a single "Source Offensive" game
     configuration (GameDir = csso), so Hammer resolves the converted models
     and materials and skips its configuration picker.
  2. Starts win64/hammer.exe with the VMF on the command line and waits until
     the map window has loaded.
  3. Sends the Map > Check for Problems menu command, reads the problem list
     box, and groups the entries by kind.
  4. Saves a PNG of the Hammer window and a JSON report, then closes Hammer
     without saving (nothing is edited).

Usage:
  python -I tools/hammer_check.py --csso "<csso_2.0 root>" --vmf <map.vmf> [--out DIR]
         [--timeout 600] [--keep-open] [--no-config]

Exit status: 0 when the map loaded (problems are reported, not fatal), 2 when
Hammer did not load it.
"""

import argparse
import ctypes
import ctypes.wintypes as wt
import json
import os
import re
import subprocess
import sys
import time
from collections import Counter

user32 = ctypes.WinDLL("user32", use_last_error=True)
gdi32 = ctypes.WinDLL("gdi32", use_last_error=True)

WM_COMMAND = 0x0111
WM_CLOSE = 0x0010
WM_GETTEXTLENGTH = 0x000E
BM_CLICK = 0x00F5
LB_GETCOUNT = 0x018B
LB_GETTEXT = 0x0189
LB_GETTEXTLEN = 0x018A
MF_BYPOSITION = 0x0400
PW_RENDERFULLCONTENT = 0x2

LRESULT = ctypes.c_ssize_t
WNDENUMPROC = ctypes.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)

user32.SendMessageW.restype = LRESULT
user32.SendMessageW.argtypes = [wt.HWND, wt.UINT, wt.WPARAM, wt.LPARAM]
user32.PostMessageW.argtypes = [wt.HWND, wt.UINT, wt.WPARAM, wt.LPARAM]
user32.EnumWindows.argtypes = [WNDENUMPROC, wt.LPARAM]
user32.EnumChildWindows.argtypes = [wt.HWND, WNDENUMPROC, wt.LPARAM]
user32.GetWindowThreadProcessId.argtypes = [wt.HWND, ctypes.POINTER(wt.DWORD)]
user32.GetWindowTextW.argtypes = [wt.HWND, wt.LPWSTR, ctypes.c_int]
user32.GetClassNameW.argtypes = [wt.HWND, wt.LPWSTR, ctypes.c_int]
user32.GetMenu.restype = wt.HMENU
user32.GetMenu.argtypes = [wt.HWND]
user32.GetSubMenu.restype = wt.HMENU
user32.GetSubMenu.argtypes = [wt.HMENU, ctypes.c_int]
user32.GetMenuItemCount.argtypes = [wt.HMENU]
user32.GetMenuItemID.restype = wt.UINT
user32.GetMenuItemID.argtypes = [wt.HMENU, ctypes.c_int]
user32.GetMenuStringW.argtypes = [wt.HMENU, wt.UINT, wt.LPWSTR, ctypes.c_int, wt.UINT]
user32.GetWindowRect.argtypes = [wt.HWND, ctypes.POINTER(wt.RECT)]
user32.PrintWindow.argtypes = [wt.HWND, wt.HDC, wt.UINT]
user32.IsWindowVisible.argtypes = [wt.HWND]
user32.GetDC.restype = wt.HDC
user32.GetDC.argtypes = [wt.HWND]
user32.ReleaseDC.argtypes = [wt.HWND, wt.HDC]
gdi32.CreateCompatibleDC.restype = wt.HDC
gdi32.CreateCompatibleDC.argtypes = [wt.HDC]
gdi32.CreateCompatibleBitmap.restype = wt.HBITMAP
gdi32.CreateCompatibleBitmap.argtypes = [wt.HDC, ctypes.c_int, ctypes.c_int]
gdi32.SelectObject.restype = wt.HGDIOBJ
gdi32.SelectObject.argtypes = [wt.HDC, wt.HGDIOBJ]
gdi32.DeleteObject.argtypes = [wt.HGDIOBJ]
gdi32.DeleteDC.argtypes = [wt.HDC]
gdi32.GetDIBits.argtypes = [wt.HDC, wt.HBITMAP, wt.UINT, wt.UINT, ctypes.c_void_p, ctypes.c_void_p, wt.UINT]

CONFIG_NAME = "Source Offensive"


# --- Hammer game configuration ---------------------------------------------

def game_config(root: str) -> str:
    """A GameConfig.txt with one CSSO configuration for the win64 tools."""
    tools = os.path.join(root, "win64")
    game = os.path.join(root, "csso")
    keys = [
        ("GameData0", os.path.join(tools, "csso.fgd")),
        ("TextureFormat", "5"),
        ("MapFormat", "4"),
        ("DefaultTextureScale", "0.250000"),
        ("DefaultLightmapScale", "16"),
        ("GameExe", os.path.join(root, "csso_win64.exe")),
        ("DefaultSolidEntity", "func_detail"),
        ("DefaultPointEntity", "info_player_terrorist"),
        ("BSP", os.path.join(tools, "vbsp.exe")),
        ("Vis", os.path.join(tools, "vvis.exe")),
        ("Light", os.path.join(tools, "vrad.exe")),
        ("GameExeDir", root),
        ("MapDir", os.path.join(game, "maps")),
        ("BSPDir", os.path.join(game, "maps")),
        ("CordonTexture", "tools\\toolsskybox"),
        ("MaterialExcludeCount", "0"),
    ]
    body = "".join(f'\t\t\t\t"{k}"\t\t"{v}"\n' for k, v in keys)
    return (
        '"Configs"\n{\n\t"Games"\n\t{\n'
        f'\t\t"{CONFIG_NAME}"\n\t\t{{\n'
        f'\t\t\t"GameDir"\t\t"{game}"\n'
        '\t\t\t"Hammer"\n\t\t\t{\n'
        f"{body}"
        "\t\t\t}\n\t\t}\n\t}\n"
        '\t"SDKVersion"\t\t"5"\n}\n'
    )


def write_game_config(root: str) -> str:
    path = os.path.join(root, "win64", "GameConfig.txt")
    if os.path.exists(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            if f'"{CONFIG_NAME}"' in f.read():
                return path
        os.replace(path, path + ".bak")
    with open(path, "w", encoding="utf-8", newline="\r\n") as f:
        f.write(game_config(root))
    return path


# --- Win32 helpers -----------------------------------------------------------

def window_text(hwnd) -> str:
    buf = ctypes.create_unicode_buffer(512)
    user32.GetWindowTextW(hwnd, buf, 512)
    return buf.value


def class_name(hwnd) -> str:
    buf = ctypes.create_unicode_buffer(256)
    user32.GetClassNameW(hwnd, buf, 256)
    return buf.value


def process_windows(pid: int) -> list:
    found = []

    def cb(hwnd, _):
        owner = wt.DWORD()
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
        if owner.value == pid and user32.IsWindowVisible(hwnd):
            found.append(hwnd)
        return True

    user32.EnumWindows(WNDENUMPROC(cb), 0)
    return found


def children(hwnd) -> list:
    found = []

    def cb(child, _):
        found.append(child)
        return True

    user32.EnumChildWindows(hwnd, WNDENUMPROC(cb), 0)
    return found


def find_window(pid: int, pattern: str):
    rx = re.compile(pattern, re.I)
    for hwnd in process_windows(pid):
        if rx.search(window_text(hwnd)):
            return hwnd
    return None


def click_button(dialog, label: str) -> bool:
    for child in children(dialog):
        if class_name(child) == "Button" and window_text(child).replace("&", "").lower() == label.lower():
            user32.SendMessageW(child, BM_CLICK, 0, 0)
            return True
    return False


def menu_command(hwnd, label: str):
    """The command id of the first menu item whose text starts with label."""
    want = label.replace("&", "").lower()

    def walk(menu):
        for i in range(user32.GetMenuItemCount(menu)):
            buf = ctypes.create_unicode_buffer(256)
            user32.GetMenuStringW(menu, i, buf, 256, MF_BYPOSITION)
            text = buf.value.replace("&", "").split("\t")[0].lower()
            sub = user32.GetSubMenu(menu, i)
            if sub:
                found = walk(sub)
                if found is not None:
                    return found
            elif text.startswith(want):
                return user32.GetMenuItemID(menu, i)
        return None

    menu = user32.GetMenu(hwnd)
    return walk(menu) if menu else None


def list_box_items(listbox) -> list:
    items = []
    for i in range(user32.SendMessageW(listbox, LB_GETCOUNT, 0, 0)):
        n = user32.SendMessageW(listbox, LB_GETTEXTLEN, i, 0)
        if n < 0:
            continue
        buf = ctypes.create_unicode_buffer(n + 1)
        user32.SendMessageW(listbox, LB_GETTEXT, i, ctypes.addressof(buf))
        items.append(buf.value)
    return items


def capture(hwnd, path: str) -> bool:
    """PrintWindow renders the window even when it is covered."""
    try:
        from PIL import Image
    except ImportError:
        return False
    rect = wt.RECT()
    user32.GetWindowRect(hwnd, ctypes.byref(rect))
    w, h = rect.right - rect.left, rect.bottom - rect.top
    if w <= 0 or h <= 0:
        return False
    screen = user32.GetDC(None)
    mem = gdi32.CreateCompatibleDC(screen)
    bmp = gdi32.CreateCompatibleBitmap(screen, w, h)
    gdi32.SelectObject(mem, bmp)
    user32.PrintWindow(hwnd, mem, PW_RENDERFULLCONTENT)

    class BITMAPINFOHEADER(ctypes.Structure):
        _fields_ = [("biSize", wt.DWORD), ("biWidth", wt.LONG), ("biHeight", wt.LONG),
                    ("biPlanes", wt.WORD), ("biBitCount", wt.WORD), ("biCompression", wt.DWORD),
                    ("biSizeImage", wt.DWORD), ("biXPelsPerMeter", wt.LONG), ("biYPelsPerMeter", wt.LONG),
                    ("biClrUsed", wt.DWORD), ("biClrImportant", wt.DWORD)]

    header = BITMAPINFOHEADER(ctypes.sizeof(BITMAPINFOHEADER), w, -h, 1, 32, 0, 0, 0, 0, 0, 0)
    pixels = ctypes.create_string_buffer(w * h * 4)
    gdi32.GetDIBits(mem, bmp, 0, h, pixels, ctypes.byref(header), 0)
    gdi32.DeleteObject(bmp)
    gdi32.DeleteDC(mem)
    user32.ReleaseDC(None, screen)
    Image.frombuffer("RGB", (w, h), pixels, "raw", "BGRX", 0, 1).save(path)
    return True


# --- The check ---------------------------------------------------------------

def problem_kind(entry: str) -> str:
    """'Invalid texture (mapconv/x)' -> 'Invalid texture'; entity names too."""
    return re.sub(r"\s*\([^)]*\)", "", entry).strip()


def wait_for(fn, timeout: float, step: float = 1.0):
    end = time.time() + timeout
    while time.time() < end:
        value = fn()
        if value:
            return value
        time.sleep(step)
    return None


def run(args) -> int:
    root = os.path.abspath(args.csso)
    vmf = os.path.abspath(args.vmf)
    out = os.path.abspath(args.out or os.path.dirname(vmf))
    os.makedirs(out, exist_ok=True)
    stem = os.path.splitext(os.path.basename(vmf))[0]
    report = {"vmf": vmf, "loaded": False, "problems": {}, "problem_count": 0}

    if not args.no_config:
        report["game_config"] = write_game_config(root)

    tools = os.path.join(root, "win64")
    start = time.time()
    proc = subprocess.Popen([os.path.join(tools, "hammer.exe"), "-nop4", vmf], cwd=tools)
    try:
        def loaded():
            # The configuration picker appears when more than one config exists.
            picker = find_window(proc.pid, r"game configuration")
            if picker:
                click_button(picker, "OK")
            return find_window(proc.pid, re.escape(stem) + r"\.vmf")

        main = wait_for(loaded, args.timeout, 2.0)
        if not main:
            print(f"hammer: {stem}.vmf did not load within {args.timeout}s", file=sys.stderr)
            return 2
        # The title appears before the document finishes loading; wait for the
        # message pump to answer again.
        user32.SendMessageW(main, WM_GETTEXTLENGTH, 0, 0)
        time.sleep(3)
        report["loaded"] = True
        report["load_seconds"] = round(time.time() - start, 1)

        # The Messages pane is a custom MFC view (AfxFrameOrView140s) with no
        # text control behind it, so its log cannot be read; the screenshot
        # shows its last lines.

        command = menu_command(main, "Check for Problems")
        if command is None:
            print("hammer: Map > Check for Problems not found in the menu", file=sys.stderr)
        else:
            user32.PostMessageW(main, WM_COMMAND, command, 0)
            dialog = wait_for(lambda: find_window(proc.pid, r"check map for problems|no errors"), 120, 1.0)
            if dialog:
                entries = []
                for child in children(dialog):
                    if class_name(child) == "ListBox":
                        entries = list_box_items(child)
                kinds = Counter(problem_kind(e) for e in entries)
                details = Counter(entries)
                report["problem_count"] = len(entries)
                report["problems"] = dict(kinds.most_common())
                report["problem_details"] = dict(details.most_common(50))
                png = os.path.join(out, f"{stem}_hammer_problems.png")
                if capture(main, png):
                    report["screenshot_problems"] = png
                if not click_button(dialog, "Close"):
                    user32.PostMessageW(dialog, WM_CLOSE, 0, 0)
            else:
                # Hammer shows a plain message box when the map is clean.
                report["problems_dialog"] = "not found"

        png = os.path.join(out, f"{stem}_hammer.png")
        if capture(main, png):
            report["screenshot"] = png
    finally:
        if not args.keep_open and proc.poll() is None:
            # Nothing was edited, so there is nothing to save; a "save
            # changes?" prompt would block WM_CLOSE, hence the kill fallback.
            for hwnd in process_windows(proc.pid):
                user32.PostMessageW(hwnd, WM_CLOSE, 0, 0)
            try:
                proc.wait(10)
            except subprocess.TimeoutExpired:
                proc.kill()

    path = os.path.join(out, f"{stem}_hammer.json")
    with open(path, "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2, ensure_ascii=False)
    print(f"{stem}: loaded in {report.get('load_seconds')}s, {report['problem_count']} problem(s)")
    for kind, count in report["problems"].items():
        print(f"  {count:6d}  {kind}")
    print(f"report: {path}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--csso", required=True, help="CSSO install root (holds csso/ and win64/)")
    ap.add_argument("--vmf", required=True, help="map to open")
    ap.add_argument("--out", help="report directory (default: next to the VMF)")
    ap.add_argument("--timeout", type=float, default=600, help="seconds to wait for the map to load")
    ap.add_argument("--keep-open", action="store_true", help="leave Hammer running")
    ap.add_argument("--no-config", action="store_true", help="do not write win64/GameConfig.txt")
    return run(ap.parse_args())


if __name__ == "__main__":
    sys.exit(main())
