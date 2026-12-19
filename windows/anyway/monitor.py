"""Focused, opt-in position nudging and a view of the original playback session."""
from __future__ import annotations

import math
import time

from PySide6.QtCore import QEvent, Qt, QTimer
from PySide6.QtWidgets import (QCheckBox, QDialog, QDoubleSpinBox, QHBoxLayout,
                               QLabel, QScrollArea, QVBoxLayout)

from .language import tr

K = Qt.Key
DIRECTIONS = {K.Key_W: (0, 1), K.Key_Up: (0, 1), K.Key_S: (0, -1), K.Key_Down: (0, -1),
              K.Key_A: (-1, 0), K.Key_Left: (-1, 0), K.Key_D: (1, 0), K.Key_Right: (1, 0)}


def vector(keys, step, fast):
    held = {DIRECTIONS[key] for key in keys if key in DIRECTIONS}
    x = sum(p[0] for p in held)
    y = sum(p[1] for p in held)
    length = math.hypot(x, y)
    if length == 0:
        return None
    distance = step * (5 if fast else 1) / length
    return x * distance, y * distance


class FocusPad(QLabel):
    def __init__(self, panel):
        super().__init__(tr("控制区"))
        self.panel = panel
        self.setAccessibleName(tr("控制区"))
        self.setAccessibleDescription(tr("点击此处聚焦，然后按 WASD 或方向键。按住 Shift 加速 5 倍。"))
        self.setFocusPolicy(Qt.StrongFocus)
        self.setAlignment(Qt.AlignCenter)
        self.setMinimumHeight(82)
        self.setStyleSheet("QLabel{border:1px solid #91877e;border-radius:10px} "
                           "QLabel:focus{border:3px solid #8966e6;font-weight:bold}")
        self.held = set()
        self.fast = False
        self.last = -math.inf
        self.timer = QTimer(self)
        self.timer.setInterval(40)
        self.timer.timeout.connect(self.tick)

    def reset(self):
        self.timer.stop()
        self.held.clear()
        self.fast = False
        self.setText(tr("控制区"))

    def focusInEvent(self, event):
        super().focusInEvent(event)
        self.setText(tr("已启用 · WASD / ↑ ↓ ← →") if self.panel.enabled.isChecked() else tr("控制区"))

    def focusOutEvent(self, event):
        self.reset()
        super().focusOutEvent(event)

    def keyPressEvent(self, event):
        if not self.panel.enabled.isChecked() or not self.hasFocus():
            return super().keyPressEvent(event)
        if event.modifiers() & (Qt.AltModifier | Qt.ControlModifier | Qt.MetaModifier):
            self.reset()
            return super().keyPressEvent(event)
        if event.key() == K.Key_Shift:
            self.fast = True
        elif event.key() in DIRECTIONS:
            if not event.isAutoRepeat():
                self.held.add(event.key())
                self.fast = bool(event.modifiers() & Qt.ShiftModifier)
                self.timer.start()
                self.tick()
        else:
            return super().keyPressEvent(event)
        event.accept()

    def keyReleaseEvent(self, event):
        if not self.panel.enabled.isChecked() or event.key() not in (*DIRECTIONS, K.Key_Shift):
            return super().keyReleaseEvent(event)
        if not event.isAutoRepeat():
            if event.key() == K.Key_Shift:
                self.fast = False
            self.held.discard(event.key())
            if not self.held:
                self.timer.stop()
        event.accept()

    def tick(self):
        if not self.hasFocus() or not self.panel.enabled.isChecked() or not self.isVisible():
            self.reset()
            return
        now = time.monotonic()
        workbench = self.panel.workbench
        if workbench._device_busy or now - self.last < (1 if self.panel.target[0] == "harmony" else .2):
            return
        move = vector(self.held, self.panel.step.value(), self.fast)
        if move is not None:
            self.last = now
            self.panel.send(*move)


class NudgePanel(QDialog):
    def __init__(self, parent):
        super().__init__(parent)
        self.workbench = parent
        self.setWindowTitle(tr("键盘微调"))
        self.setMinimumWidth(415)
        layout = QVBoxLayout(self)
        self.nickname = QLabel()
        self.nickname.setTextFormat(Qt.PlainText)
        self.coordinates = QLabel()
        layout.addWidget(self.nickname)
        layout.addWidget(self.coordinates)
        row = QHBoxLayout()
        row.addWidget(QLabel(tr("步长（米）")))
        self.step = QDoubleSpinBox()
        self.step.setAccessibleName(tr("步长（米）"))
        self.step.setRange(.1, 100)
        self.step.setValue(1)
        row.addWidget(self.step)
        self.enabled = QCheckBox(tr("启用微调"))
        row.addWidget(self.enabled)
        layout.addLayout(row)
        self.pad = FocusPad(self)
        self.pad.setEnabled(False)
        layout.addWidget(self.pad)
        for message in [tr("点击此处聚焦，然后按 WASD 或方向键。按住 Shift 加速 5 倍。"),
                        tr("微调从单点坐标开始，仅控制一台设备。离开控制区后停止连续发送。")]:
            label = QLabel(message)
            label.setWordWrap(True)
            layout.addWidget(label)
        self.error = QLabel()
        self.error.setTextFormat(Qt.PlainText)
        self.error.setWordWrap(True)
        layout.addWidget(self.error)
        parent._button(tr("完成"), self.accept, layout)
        self.enabled.toggled.connect(self.toggle)
        self.finished.connect(lambda: self.enabled.setChecked(False))

    def prepare(self, target, point):
        self.target = target
        self.nickname.setText(self.workbench._alias(target))
        self.point = point
        self.error.clear()
        self.coordinates.setText(f"{point.latitude:.8f}, {point.longitude:.8f}")

    def toggle(self, checked):
        self.pad.setEnabled(checked)
        if checked:
            self.pad.setFocus()
        else:
            self.pad.reset()

    def changeEvent(self, event):
        if event.type() == QEvent.ActivationChange and not self.isActiveWindow() and hasattr(self, "pad"):
            self.pad.reset()
        super().changeEvent(event)

    def send(self, east, north):
        w, target = self.workbench, self.target
        if w.runners or w._device_busy or target != w.device_combo.currentData():
            self.enabled.setChecked(False)
            return
        updated = self.point.moved(east, north)
        def success(stamp):
            self.point = updated
            self.coordinates.setText(f"{updated.latitude:.8f}, {updated.longitude:.8f}")
            w.latitude.setText(f"{updated.latitude:.8f}")
            w.longitude.setText(f"{updated.longitude:.8f}")
            w._point_sent(target, updated, stamp)
        def failure(message):
            self.enabled.setChecked(False)
            self.error.setText(tr("位置写入失败，已停用微调。") + " " + message)
        w.send_coordinate(target, updated, success, failure)


class FloatingMonitor(QDialog):
    def __init__(self, parent):
        super().__init__(parent, Qt.Tool | Qt.WindowStaysOnTopHint | Qt.WindowCloseButtonHint |
                        Qt.WindowTitleHint | Qt.WindowSystemMenuHint)
        self.workbench = parent
        self.setWindowTitle("AnyWay · " + tr("悬浮窗"))
        self.setSizeGripEnabled(True)
        self.resize(390, 285)
        self.setMinimumSize(300, 220)
        layout = QVBoxLayout(self)
        self.state = QLabel()
        self.state.setWordWrap(True)
        self.state.setTextFormat(Qt.PlainText)
        layout.addWidget(self.state)
        self.detail = QLabel()
        self.detail.setAccessibleName(tr("模拟进度"))
        self.detail.setTextFormat(Qt.PlainText)
        self.detail.setTextInteractionFlags(Qt.TextSelectableByMouse | Qt.TextSelectableByKeyboard)
        self.detail.setAlignment(Qt.AlignTop | Qt.AlignLeft)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setWidget(self.detail)
        layout.addWidget(scroll, 1)
        self.message = QLabel()
        self.message.setTextFormat(Qt.PlainText)
        self.message.setWordWrap(True)
        self.message.setMaximumHeight(65)
        layout.addWidget(self.message)
        row = QHBoxLayout()
        self.pause = parent._button(tr("暂停"), parent.toggle_pause, row)
        self.stop = parent._button(tr("停止"), parent.stop_route, row)
        self.restore = parent._button(tr("全部恢复"), parent.restore_all, row)
        layout.addLayout(row)
        self.setAccessibleDescription(tr("关闭悬浮窗不会停止模拟。"))
        self.timer = QTimer(self)
        self.timer.timeout.connect(self.refresh)

    def showEvent(self, event):
        super().showEvent(event)
        self.refresh()
        self.timer.start(200)

    def hideEvent(self, event):
        self.timer.stop()
        super().hideEvent(event)

    def refresh(self):
        w = self.workbench
        state = tr("已暂停") if w.clock.paused else tr("运行中")
        self.state.setText((state if w.runners else tr("当前未回放")) + f"  ·  {w.clock.rate:g}×  ·  " +
                           tr("异常注入") + " " + w.fault_plan.title)
        lines = []
        for key, (alias, point) in w.journal.positions.items():
            progress = w.progress.get(key)
            suffix = f"  ·  {progress:.1%}" if progress is not None else ""
            lines.append(f"{alias}{suffix}\n{point.latitude:.8f}, {point.longitude:.8f}")
        self.detail.setText("\n\n".join(lines) or tr("尚无成功写入的位置"))
        self.message.setText(w.status.text())
        self.message.setToolTip(w.status.text())
        self.pause.setText(w.pause_button.text())
        self.pause.setAccessibleName(self.pause.text())
        self.pause.setEnabled(w.pause_button.isEnabled())
        self.stop.setEnabled(w.stop_button.isEnabled())
        self.restore.setEnabled(w.restore_button.isEnabled())
