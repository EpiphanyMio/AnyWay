from PySide6.QtWidgets import QCheckBox, QComboBox, QDialog, QHBoxLayout, QLabel, QVBoxLayout

from .language import tr
from .playback import Pair, Role


class RolePanel(QDialog):
    def __init__(self, parent):
        super().__init__(parent)
        self.workbench = parent
        self.setWindowTitle(tr("多设备协同"))
        self.setMinimumWidth(450)
        layout = QVBoxLayout(self)
        self.enabled = QCheckBox(tr("仅运行 A / B"))
        layout.addWidget(self.enabled)
        pair = parent.pair
        self.enabled.setChecked(pair is not None)
        self.rows = []
        for index, role in enumerate((pair.a, pair.b) if pair else (None, None)):
            row = QHBoxLayout()
            letter = "AB"[index]
            row.addWidget(QLabel(letter))
            device = QComboBox()
            device.setAccessibleName(letter + " · " + tr("目标设备"))
            device.addItem("—")
            for i in range(parent.device_combo.count()):
                device.addItem(parent.device_combo.itemText(i), parent.device_combo.itemData(i))
            if role:
                self.select(device, role.target)
            elif device.count() > index + 1:
                device.setCurrentIndex(index + 1)
            row.addWidget(device, 1)
            mode = QComboBox()
            mode.setAccessibleName(letter + " · " + tr("角色"))
            mode.addItems([tr("移动路线"), tr("静止点")])
            mode.setCurrentIndex(int(role.hold) if role else index)
            row.addWidget(mode)
            self.enabled.toggled.connect(device.setEnabled)
            self.enabled.toggled.connect(mode.setEnabled)
            for field in (device, mode):
                field.setEnabled(self.enabled.isChecked())
            self.rows.append((device, mode))
            layout.addLayout(row)
        for text in (tr("静止点使用对应草稿的单点坐标，仅在启动时写入。移动路线支持实时编辑。"),
                     tr("一台设备失败时其余设备继续运行。"), tr("开始时间差以成功写入为准。")):
            label = QLabel(text)
            label.setWordWrap(True)
            layout.addWidget(label)
        self.notice = QLabel()
        layout.addWidget(self.notice)
        row = QHBoxLayout()
        row.addStretch()
        parent._button(tr("取消"), self.reject, row)
        parent._button(tr("应用"), self.save, row).setDefault(True)
        layout.addLayout(row)

    @staticmethod
    def select(combo, key):
        combo.setCurrentIndex(next((i for i in range(combo.count()) if combo.itemData(i) == key), 0))

    def save(self):
        pair = None
        if self.enabled.isChecked():
            pair = Pair(*(Role(device.currentData(), mode.currentIndex() == 1) for device, mode in self.rows))
            try:
                pair.resolve(self.workbench.available_targets())
            except ValueError as exc:
                self.notice.setText(str(exc))
                return
        self.workbench.pair = pair
        self.workbench._update_action_state()
        self.workbench.update_summary()
        self.accept()
