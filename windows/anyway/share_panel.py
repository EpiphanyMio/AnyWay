from __future__ import annotations

import math
import time

from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QImage, QPixmap
from PySide6.QtWidgets import QComboBox, QDialog, QHBoxLayout, QLabel, QVBoxLayout
import qrcode

from .lan_share import Snapshot, interfaces
from .language import tr


def qr_image(code):
    qr = qrcode.QRCode(border=4, error_correction=qrcode.constants.ERROR_CORRECT_M)
    qr.add_data(code)
    matrix = qr.get_matrix()
    n = len(matrix)
    pixels = bytes(0 if dot else 255 for row in matrix for dot in row)
    return QImage(pixels, n, n, n, QImage.Format_Grayscale8).copy().scaled(n * 5, n * 5)


class SharePanel(QDialog):
    def __init__(self, parent, data):
        super().__init__(parent)
        self.data = data
        self.snapshot = None
        self.setWindowTitle(tr("局域网分享"))
        self.setMinimumWidth(440)
        layout = QVBoxLayout(self)
        for text in (tr("只读快照 · JSON 配置 · {0} 字节", len(data)),
                     tr("只在可信局域网使用。配置通过明文 HTTP 发送，同网可监听流量的人可能看到路线和令牌。"),
                     tr("请在 iPhone 上选择「扫码导入」。二维码 2 分钟后失效。")):
            line = QLabel(text)
            line.setWordWrap(True)
            layout.addWidget(line)
        self.choice = QComboBox()
        self.choice.setAccessibleName(tr("选择本机局域网地址"))
        self.choice.addItem(tr("选择本机局域网地址"))
        for name, address in interfaces():
            self.choice.addItem(f"{name} · {address.ip}", address)
        layout.addWidget(self.choice)
        self.qr = QLabel()
        self.qr.setAccessibleName(tr("扫码导入"))
        self.qr.setAlignment(Qt.AlignCenter)
        layout.addWidget(self.qr)
        self.status = QLabel(tr("未找到可用的私有 IPv4 网络。") if self.choice.count() < 2 else "")
        self.status.setWordWrap(True)
        layout.addWidget(self.status)
        row = QHBoxLayout()
        self.begin = parent._button(tr("开始分享"), self.start, row)
        self.begin.setEnabled(False)
        self.choice.currentIndexChanged.connect(lambda index: self.begin.setEnabled(index > 0))
        self.stop = parent._button(tr("停止分享"), self.cancel, row)
        self.stop.setEnabled(False)
        parent._button(tr("完成"), self.accept, row)
        layout.addLayout(row)
        self.timer = QTimer(self)
        self.timer.timeout.connect(self.tick)
        self.finished.connect(self.cancel)

    def start(self):
        if self.snapshot:
            return
        try:
            self.snapshot = Snapshot(self.choice.currentData(), self.data)
            self.qr.setPixmap(QPixmap.fromImage(qr_image(self.snapshot.code)))
        except Exception as exc:
            self.cancel()
            self.status.setText(str(exc))
            return
        self.choice.setEnabled(False)
        self.begin.setEnabled(False)
        self.stop.setEnabled(True)
        self.timer.start(250)
        self.tick()

    def tick(self):
        if not self.snapshot:
            return
        if self.snapshot.status == "waiting":
            self.status.setText(tr("等待手机确认，剩余 {0} 秒", max(0, math.ceil(self.snapshot.expires - time.monotonic()))))
        else:
            self.cancel()

    def cancel(self):
        if self.snapshot:
            self.timer.stop()
            self.snapshot.close()
            self.status.setText(tr({"canceled": "分享已取消", "expired": "分享已超时，端口已关闭。",
                                    "failed": "传输失败，已停止分享。", "complete": "配置已送达，分享已关闭。"}[
                                        self.snapshot.status]))
            self.snapshot = None
            self.qr.clear()
            self.choice.setEnabled(True)
            self.begin.setEnabled(self.choice.currentIndex() > 0)
            self.stop.setEnabled(False)
