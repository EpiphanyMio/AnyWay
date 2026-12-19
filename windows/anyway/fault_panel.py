from pathlib import Path

from PySide6.QtWidgets import (QComboBox, QDialog, QDoubleSpinBox, QFileDialog, QFormLayout,
                               QHBoxLayout, QLabel, QLineEdit, QSpinBox, QVBoxLayout)

from .faults import FaultPlan, MODES
from .language import tr


class FaultPanel(QDialog):
    def __init__(self, parent):
        super().__init__(parent)
        self.workbench = parent
        self.setWindowTitle(tr("异常注入"))
        self.setMinimumWidth(456)
        self.layout_box = QVBoxLayout(self)
        self.note(tr("此模式只改变发送节奏或坐标，不会关闭 GPS、断开网络或修改系统精度值。"))
        self.note(tr("HarmonyOS 暂不支持实时异常注入。请关闭注入或取消选择 HarmonyOS。"))
        self.form = QFormLayout()
        self.layout_box.addLayout(self.form)
        self.mode = QComboBox()
        for key, label in MODES.items():
            self.mode.addItem(tr(label), key)
        plan = parent.fault_plan
        self.mode.setCurrentIndex(self.mode.findData(plan.mode))
        self.form.addRow(tr("本次模式"), self.mode)
        self.seed = QLineEdit(str(plan.seed))
        self.seed.setMaxLength(10)
        self.form.addRow(tr("固定种子"), self.seed)
        self.start, self.duration, self.count, self.offset, self.interval = (
            QDoubleSpinBox(), QDoubleSpinBox(), QSpinBox(), QDoubleSpinBox(), QDoubleSpinBox())
        for field, title, low, high, value in [
                (self.start, "开始时间（秒）", 1, 3600, plan.start),
                (self.duration, "持续时间（秒）", .5, 300, plan.duration),
                (self.count, "注入次数", 1, 20, plan.count),
                (self.offset, "偏移（米）", 1, 1000, plan.offset),
                (self.interval, "更新间隔（秒）", 1, 10, plan.interval)]:
            field.setRange(low, high)
            field.setValue(value)
            self.form.addRow(tr(title), field)
        self.mode.currentIndexChanged.connect(self.enable_fields)
        self.enable_fields()
        self.note(tr("两次注入之间的间隔固定为 2 秒。低精度模式覆盖整段路线。"))
        self.note(tr("保留最近 10000 条注入记录。导出包含理论点、尝试写入的点和结果。"))
        self.message = self.note(tr("记录数") + " · " + str(len(parent.write_log.rows)))
        row = QHBoxLayout()
        parent._button(tr("发送记录") + " · JSON", self.export, row)
        row.addStretch()
        parent._button(tr("取消"), self.reject, row)
        save = parent._button(tr("应用"), self.save, row)
        save.setEnabled(not parent.runners)
        save.setDefault(True)
        self.layout_box.addLayout(row)

    def note(self, text):
        label = QLabel(text)
        label.setWordWrap(True)
        self.layout_box.addWidget(label)
        return label

    def enable_fields(self):
        mode = self.mode.currentData()
        self.mode.setEnabled(not self.workbench.runners)
        self.seed.setEnabled(not self.workbench.runners and mode != "off")
        for field in (self.start, self.duration, self.count):
            field.setEnabled(self.seed.isEnabled() and mode in ("skip", "freeze", "spike"))
        self.offset.setEnabled(self.seed.isEnabled() and mode in ("spike", "coarse"))
        self.interval.setEnabled(self.seed.isEnabled() and mode == "coarse")

    def save(self):
        try:
            mode = self.mode.currentData()
            seed = int(self.seed.text()) if self.seed.text().isascii() and self.seed.text().isdigit() else -1
            self.workbench.fault_plan = FaultPlan() if mode == "off" else FaultPlan(
                mode, seed, self.start.value(), self.duration.value(), self.count.value(),
                self.offset.value(), self.interval.value())
        except ValueError as exc:
            self.message.setText(str(exc))
            return
        self.workbench.status.setText(tr("异常注入") + " · " + self.workbench.fault_plan.title)
        self.accept()

    def export(self):
        file, _ = QFileDialog.getSaveFileName(self, tr("发送记录"), "AnyWay-writes.json", "JSON (*.json)")
        if file:
            try:
                Path(file).write_text(self.workbench.write_log.export(), encoding="utf-8")
                self.message.setText(tr("注入记录已导出。"))
            except OSError as exc:
                self.message.setText(tr("导出失败。{0}", exc))
