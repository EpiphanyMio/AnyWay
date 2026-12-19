"""Non-modal editor for the current workbench's reference circles."""
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtWidgets import (QComboBox, QDialog, QDoubleSpinBox, QFileDialog, QFormLayout,
                               QHBoxLayout, QLabel, QLineEdit, QListWidget, QPushButton, QVBoxLayout)

from .core import Coordinate
from .language import tr


class FencePanel(QDialog):
    def __init__(self, parent):
        super().__init__(parent)
        self.workbench = parent
        self.journal = parent.journal
        self.setWindowTitle(tr("围栏"))
        self.resize(630, 570)
        layout = QVBoxLayout(self)
        self.choice = QComboBox()
        self.choice.setAccessibleName(tr("围栏"))
        self.choice.currentIndexChanged.connect(self.populate)
        layout.addWidget(self.choice)
        form = QFormLayout()
        self.lat, self.lon = QLineEdit(), QLineEdit()
        form.addRow(tr("纬度"), self.lat)
        form.addRow(tr("经度"), self.lon)
        self.radius, self.dwell, self.margin = QDoubleSpinBox(), QDoubleSpinBox(), QDoubleSpinBox()
        for field, title, low, high, initial in [
                (self.radius, tr("半径（米）"), 1, 100000, 100),
                (self.dwell, tr("停留（秒）"), 1, 86400, 10),
                (self.margin, tr("滞回（米）"), 0, 1000, 2)]:
            field.setRange(low, high)
            field.setValue(initial)
            field.setKeyboardTracking(False)
            form.addRow(title, field)
        layout.addLayout(form)
        buttons = QHBoxLayout()
        layout.addLayout(buttons)
        self.use_point = parent._button(tr("使用单点坐标"), self.from_point, buttons)
        self.remove = parent._button(tr("移除围栏"), self.delete_fence, buttons)
        self.save = parent._button(tr("添加围栏"), self.save_fence, buttons)
        self.save.setDefault(True)
        self.message = QLabel()
        self.message.setWordWrap(True)
        layout.addWidget(self.message)
        header = QLabel(tr("本地参考事件"))
        header.setObjectName("appSubtitle")
        layout.addWidget(header)
        hint = QLabel(tr("根据成功写入的坐标计算。设备上的应用和系统可能产生不同的事件。"))
        hint.setWordWrap(True)
        layout.addWidget(hint)
        self.listing = QListWidget()
        self.listing.setAccessibleName(tr("本地参考事件"))
        self.listing.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
        layout.addWidget(self.listing, 1)
        self.count = QLabel()
        self.count.setToolTip(tr("显示最近 100 条。导出包含保留的全部事件。"))
        actions = QHBoxLayout()
        actions.addWidget(self.count, 1)
        parent._button("JSON", lambda: self.export(False), actions)
        parent._button("CSV", lambda: self.export(True), actions)
        parent._button(tr("完成"), self.accept, actions)
        layout.addLayout(actions)
        self.reload()
        self.refresh()

    def reload(self, key=None):
        self.choice.blockSignals(True)
        self.choice.clear()
        self.choice.addItem(tr("新建围栏"))
        for f in self.journal.fences.values():
            self.choice.addItem(f"{f.id} · {f.center.latitude:.6f}, {f.center.longitude:.6f} · {f.radius:g} m", f.id)
        self.choice.setCurrentIndex(max(0, self.choice.findData(key)))
        self.choice.blockSignals(False)
        self.populate()

    def populate(self):
        fence = self.journal.fences.get(self.choice.currentData())
        self.remove.setEnabled(fence is not None)
        self.save.setText(tr("保存修改") if fence else tr("添加围栏"))
        self.save.setAccessibleName(self.save.text())
        self.message.setText(tr("修改围栏会重置该围栏的进出和停留状态。"))
        if fence:
            self.lat.setText(str(fence.center.latitude))
            self.lon.setText(str(fence.center.longitude))
            self.radius.setValue(fence.radius)
            self.dwell.setValue(fence.dwell)
            self.margin.setValue(fence.hysteresis)
        else:
            self.from_point()

    def from_point(self):
        self.lat.setText(self.workbench.latitude.text())
        self.lon.setText(self.workbench.longitude.text())

    def save_fence(self):
        try:
            point = Coordinate(float(self.lat.text()), float(self.lon.text()))
            key = self.journal.save(point, self.radius.value(), self.dwell.value(), self.margin.value(),
                                    self.choice.currentData())
        except ValueError as exc:
            self.message.setText(str(exc) if "convert string" not in str(exc) else tr("单点坐标无效。"))
            return
        self.reload(key)
        self.workbench.draw_observations()

    def delete_fence(self):
        self.journal.remove(self.choice.currentData())
        self.reload()
        self.workbench.draw_observations()

    def refresh(self):
        self.listing.clear()
        for item in list(self.journal.events)[-100:][::-1]:
            self.listing.addItem(f"{item.timestamp[11:23]} UTC · {item.event} · {item.device} · "
                                 f"{item.fence} · {item.distanceMeters:.1f} m · {item.session[:8]}")
        self.count.setText(tr("已保留 {0} 条，已淘汰 {1} 条", len(self.journal.events), self.journal.dropped))

    def export(self, csv):
        ext = "csv" if csv else "json"
        path, _ = QFileDialog.getSaveFileName(self, tr("事件导出"), "AnyWay-events." + ext,
                                               f"{ext.upper()} (*.{ext})")
        if path:
            try:
                Path(path).write_bytes(self.journal.export(csv).encode("utf-8"))
                self.message.setText(tr("已导出事件。"))
            except OSError as exc:
                self.message.setText(tr("导出失败。{0}", exc))
