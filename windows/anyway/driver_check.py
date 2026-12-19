"""Windows checks for iPhone USB support and official repair guidance."""
from __future__ import annotations

from .language import tr

from dataclasses import dataclass
import re
import shutil
import subprocess
import sys

APPLE_HELP_URL = "https://support.apple.com/en-us/108643"
APPLE_DEVICES_URL = "https://apps.microsoft.com/detail/9np83lwlpz9k"
APPLE_DEVICES_ID = "9NP83LWLPZ9K"


@dataclass(frozen=True)
class DriverReport:
    windows: bool
    apple_usb_connected: bool | None = None
    mobile_service_installed: bool | None = None
    mobile_service_running: bool | None = None
    usb_driver_installed: bool | None = None

    @property
    def missing(self) -> tuple[str, ...]:
        if not self.windows:
            return ()
        missing = []
        if self.mobile_service_installed is False:
            missing.append("Apple Mobile Device Service")
        elif self.mobile_service_running is False:
            missing.append(tr("Apple Mobile Device Service 未运行"))
        if self.usb_driver_installed is False:
            missing.append("Apple Mobile Device USB Driver")
        return tuple(missing)

    def summary(self) -> str:
        if not self.windows:
            return tr("iOS 驱动检测仅适用于 Windows。")
        if self.missing:
            return tr("iOS 驱动未就绪。{0}", tr("、").join(self.missing))
        if (self.mobile_service_installed is None or self.mobile_service_running is None
                or self.usb_driver_installed is None):
            return tr("iOS 驱动诊断：部分组件无法确认；可补全官方设备组件后重新检测。")
        if self.apple_usb_connected is False:
            return tr("iOS 驱动已就绪，但当前未检测到通过 USB 连接的 iPhone。")
        if self.apple_usb_connected is None:
            return tr("iOS 驱动已就绪，但 Windows 未能确认 USB 设备状态。")
        return tr("iOS 驱动和 iPhone USB 设备已检测到；若 AnyWay 设备列表仍为空，请检查信任状态和开发者模式。")

    @property
    def needs_repair(self) -> bool:
        """Offer the official installer when a required component is missing or unverified."""
        return self.windows and any(value is not True for value in (
            self.mobile_service_installed, self.usb_driver_installed,
        ))

    def guide_html(self) -> str:
        if not self.windows:
            return self.summary()
        lines = [tr("<b>iOS 连接诊断</b><br>") + self.summary()]
        if self.mobile_service_running is False:
            lines.append(tr("服务已安装但未运行：打开 Windows“服务”（services.msc），找到 Apple Mobile Device Service，尝试启动或重新启动。"))
        if self.needs_repair:
            lines.append(tr("驱动补全：点击下方按钮安装 Apple 官方 <a href=\"{0}\">Apple Devices</a>；如果按钮无法自动安装，也可打开微软商店手动完成。安装后重新连接 iPhone 并再次检测。", APPLE_DEVICES_URL))
        if self.apple_usb_connected is False:
            lines.append(tr("USB 设备：目前没有检测到 Apple USB 设备。请解锁 iPhone、使用支持数据传输的线缆，并在手机提示时选择“信任此电脑”。"))
        elif self.apple_usb_connected is None:
            lines.append(tr("USB 设备状态未能确认；可打开 Windows 设备管理器检查 Apple Mobile Device USB Driver。"))
        if self.mobile_service_running is False:
            lines.append(tr("无线发现也依赖 Apple Mobile Device Service；请先启动该服务。"))
        lines.append(tr("连接排查：参考 <a href=\"{0}\">Apple 官方识别设备指南</a>。", APPLE_HELP_URL))
        return "<br>".join(lines)


def _run(args: list[str]) -> subprocess.CompletedProcess[str] | None:
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=10,
                              encoding="utf-8", errors="replace",
                              creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    except (OSError, subprocess.TimeoutExpired):
        return None


def _registry_key_exists(winreg, path: str) -> bool | None:
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, path):
            return True
    except FileNotFoundError:
        return False
    except OSError:
        return None


def probe() -> DriverReport:
    if sys.platform != "win32":
        return DriverReport(windows=False)
    import winreg

    service = _registry_key_exists(winreg, r"SYSTEM\CurrentControlSet\Services\Apple Mobile Device Service")
    # Apple Devices may register its service outside the registry view available to
    # this Python process. SCM is authoritative for both existence and run state.
    response = _run(["sc.exe", "query", "Apple Mobile Device Service"])
    running = None
    if response and response.returncode == 0:
        service = True
        # The numeric state is stable across localized Windows installations.
        match = re.search(r"STATE\s*:\s*([1-7])", response.stdout, re.IGNORECASE)
        if match:
            running = match.group(1) == "4"
    elif response and response.returncode != 0 and service is not True:
        # sc.exe reports a missing service with a nonzero return code (normally 1060).
        service = False

    driver_keys = (r"SYSTEM\CurrentControlSet\Services\usbaapl64",
                   r"SYSTEM\CurrentControlSet\Services\usbaapl",
                   r"SYSTEM\CurrentControlSet\Services\AppleMobileDeviceUSBDriver")
    key_results = [_registry_key_exists(winreg, key) for key in driver_keys]
    driver = True if True in key_results else None if None in key_results else False
    if driver is False:
        response = _run(["pnputil.exe", "/enum-drivers"])
        if response and response.returncode == 0:
            driver = bool(re.search(r"usbaapl(?:64)?\.inf", response.stdout, re.IGNORECASE))
        else:
            driver = None

    apple_usb = None
    response = _run(["pnputil.exe", "/enum-devices", "/connected"])
    if response and response.returncode == 0:
        apple_usb = bool(re.search(r"USB\\VID_05AC", response.stdout, re.IGNORECASE))

    return DriverReport(windows=True, apple_usb_connected=apple_usb,
                        mobile_service_installed=service, mobile_service_running=running,
                        usb_driver_installed=driver)


def install_apple_devices() -> str:
    """Install Apple's supported Windows device package, without installing iTunes."""
    if sys.platform != "win32":
        raise RuntimeError(tr("驱动补全仅适用于 Windows。"))
    winget = shutil.which("winget")
    if not winget:
        raise RuntimeError(tr("未找到 Windows 程序包管理器。请通过下方 Apple Devices 链接安装。"))
    args = [winget, "install", APPLE_DEVICES_ID, "--source", "msstore",
            "--accept-source-agreements", "--accept-package-agreements", "--disable-interactivity"]
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=600,
                                encoding="utf-8", errors="replace",
                                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError(tr("Apple Devices 安装未完成；请从微软商店手动安装。")) from exc
    if result.returncode:
        detail = (result.stderr or result.stdout).strip()[-500:]
        raise RuntimeError(tr("Apple Devices 安装失败：") + (detail or tr("退出码 {0}", result.returncode)))
    return tr("Apple Devices 安装完成。请重新连接 iPhone，然后再次点击“检查 iOS 驱动”。")
