"""Appearance tokens and Qt control styles for the Windows workbench."""
from pathlib import Path
from string import Template

from PySide6.QtGui import QColor, QPalette


LIGHT = {
    "window": "#f8f9fa", "surface": "#ffffff", "inset": "#f1f3f4",
    "text": "#202124", "muted": "#5f6368", "line": "#dadce0", "control": "#9aa0a6",
    "accent": "#1a73e8", "accent_hover": "#1765cc", "accent_pressed": "#185abc",
    "on_accent": "#ffffff", "tint": "#e8f0fe", "hover": "#e8f0fe", "focus": "#1765cc",
    "disabled": "#f1f3f4", "disabled_text": "#5f6368",
    "danger": "#c5221f", "danger_hover": "#fce8e6", "canvas": "#e8eaed",
}
DARK = {
    "window": "#131314", "surface": "#1e1f20", "inset": "#282a2c",
    "text": "#e3e3e3", "muted": "#c4c7c5", "line": "#444746", "control": "#80868b",
    "accent": "#d2e3fc", "accent_hover": "#e8f0fe", "accent_pressed": "#a8c7fa",
    "on_accent": "#062e6f", "tint": "#2a3b52", "hover": "#303b4a", "focus": "#d2e3fc",
    "disabled": "#303134", "disabled_text": "#9aa0a6",
    "danger": "#f28b82", "danger_hover": "#3c1d1b", "canvas": "#282a2c",
}

STYLESHEET = Template("""
    QWidget {
        color: $text;
        font-family: "Segoe UI", "Microsoft YaHei UI", sans-serif;
        font-size: 13px;
    }
    QMainWindow, #centralRoot, #sidebar, QDialog { background: $window; }
    QLabel#appTitle { font-size: 24px; font-weight: 700; }
    QLabel#appSubtitle, QLabel#noticeLabel { color: $muted; font-size: 12px; }
    QFrame#sectionCard, QFrame#mapPanel {
        background: $surface; border: 1px solid $line; border-radius: 12px;
    }
    QLabel#sectionTitle { font-size: 15px; font-weight: 600; }
    QWidget#updateBanner, QLabel#statusLabel {
        background: $tint; border: none; border-radius: 8px;
    }
    QLabel#statusLabel { padding: 7px 11px; }

    QLineEdit, QTextEdit, QComboBox, QSpinBox, QDoubleSpinBox, QListWidget {
        background: $inset; border: 1px solid $control; border-radius: 8px;
        padding: 7px 10px; selection-color: $text; selection-background-color: $tint;
    }
    QComboBox, QSpinBox, QDoubleSpinBox { padding-right: 28px; }
    QComboBox::drop-down, QSpinBox::up-button, QDoubleSpinBox::up-button,
    QSpinBox::down-button, QDoubleSpinBox::down-button {
        subcontrol-origin: border; width: 26px; border: 0; border-left: 1px solid $line;
        background: $surface;
    }
    QComboBox::drop-down { subcontrol-position: top right; margin: 1px 1px 1px 0;
                           border-top-right-radius: 6px; border-bottom-right-radius: 6px; }
    QSpinBox::up-button, QDoubleSpinBox::up-button {
        subcontrol-position: top right; margin: 1px 1px 0 0; border-top-right-radius: 6px;
    }
    QSpinBox::down-button, QDoubleSpinBox::down-button {
        subcontrol-position: bottom right; margin: 0 1px 1px 0;
        border-top: 1px solid $line; border-bottom-right-radius: 6px;
    }
    QComboBox::drop-down:hover, QSpinBox::up-button:hover, QDoubleSpinBox::up-button:hover,
    QSpinBox::down-button:hover, QDoubleSpinBox::down-button:hover { background: $hover; }
    QSpinBox::up-button:pressed, QDoubleSpinBox::up-button:pressed,
    QSpinBox::down-button:pressed, QDoubleSpinBox::down-button:pressed { background: $tint; }
    QComboBox::down-arrow, QSpinBox::down-arrow, QDoubleSpinBox::down-arrow {
        image: url("$down_arrow"); width: 12px; height: 8px;
    }
    QSpinBox::up-arrow, QDoubleSpinBox::up-arrow {
        image: url("$up_arrow"); width: 12px; height: 8px;
    }
    QComboBox::down-arrow:disabled, QSpinBox::down-arrow:disabled, QDoubleSpinBox::down-arrow:disabled {
        image: url("$disabled_down");
    }
    QSpinBox::up-arrow:disabled, QDoubleSpinBox::up-arrow:disabled { image: url("$disabled_up"); }
    QLineEdit:focus, QTextEdit:focus, QComboBox:focus, QSpinBox:focus, QDoubleSpinBox:focus,
    QListWidget:focus { border-color: $focus; }
    QLineEdit:disabled, QTextEdit:disabled, QComboBox:disabled, QSpinBox:disabled,
    QDoubleSpinBox:disabled, QComboBox::drop-down:disabled,
    QSpinBox::up-button:disabled, QDoubleSpinBox::up-button:disabled,
    QSpinBox::down-button:disabled, QDoubleSpinBox::down-button:disabled { background: $disabled; }
    QLineEdit:disabled, QComboBox:disabled, QCheckBox:disabled { color: $disabled_text; }
    QListWidget { padding: 3px; }
    QListWidget::item, QMenu::item { padding: 6px 8px; border-radius: 5px; }
    QListWidget::item:hover, QMenu::item:selected { background: $hover; }
    QListWidget::item:selected, QComboBox QAbstractItemView::item:selected {
        background: $tint; color: $text;
    }
    QMenu, QComboBox QAbstractItemView { background: $surface; border: 1px solid $control; padding: 4px; }

    QPushButton, QToolButton {
        color: $text; background: $surface; border: 1px solid $line;
        border-radius: 8px; padding: 7px 12px; min-height: 22px; font-weight: 500;
    }
    QPushButton:hover, QToolButton:hover { color: $accent; background: $hover; }
    QPushButton:pressed, QToolButton:pressed, QToolButton:checked { background: $tint; }
    QPushButton#accentButton { background: $tint; color: $accent; border-color: $tint; }
    QPushButton#accentButton:hover { background: $hover; border-color: $focus; }
    QPushButton#primaryButton { background: $accent; color: $on_accent; border-color: $accent; }
    QPushButton#primaryButton:hover { color: $on_accent; background: $accent_hover; }
    QPushButton#primaryButton:pressed { background: $accent_pressed; }
    QPushButton#stopButton { color: $danger; }
    QPushButton#stopButton:hover { background: $danger_hover; }
    QPushButton:focus, QToolButton:focus, QPushButton#primaryButton:focus,
    QPushButton#accentButton:focus, QPushButton#stopButton:focus { border: 1px dashed $focus; }
    QPushButton:disabled, QToolButton:disabled, QPushButton#primaryButton:disabled,
    QPushButton#accentButton:disabled, QPushButton#stopButton:disabled {
        background: $disabled; color: $disabled_text; border: 1px solid $line;
    }
    QCheckBox { spacing: 7px; }

    QScrollArea { border: 0; background: $window; }
    QSplitter::handle { background: transparent; }
    QSplitter::handle:hover, QSplitter::handle:pressed { background: $line; }
    QTabWidget::pane { border: none; background: $surface; }
    QTabBar::tab {
        color: $muted; background: $inset; padding: 8px 14px; border-radius: 8px;
        border: 1px solid transparent; border-bottom: 2px solid transparent;
    }
    QTabBar::tab:selected { color: $accent; background: $tint; font-weight: 600; }
    QTabBar::tab:!selected:hover { background: $hover; color: $text; }
    QTabBar::tab:focus { border-color: $focus; }
    QScrollBar:vertical { background: $window; width: 9px; margin: 3px 1px; }
    QScrollBar::handle:vertical { background: $control; border-radius: 3px; min-height: 26px; }
    QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical { height: 0; }
    QScrollBar::add-page:vertical, QScrollBar::sub-page:vertical { background: transparent; }
""")


def workbench_theme(dark):
    colors = DARK if dark else LIGHT
    palette = QPalette()
    for role, token in (
        (QPalette.ColorRole.Window, "window"),
        (QPalette.ColorRole.WindowText, "text"),
        (QPalette.ColorRole.Base, "inset"),
        (QPalette.ColorRole.AlternateBase, "surface"),
        (QPalette.ColorRole.Text, "text"),
        (QPalette.ColorRole.Button, "surface"),
        (QPalette.ColorRole.ButtonText, "text"),
        (QPalette.ColorRole.Highlight, "accent"),
        (QPalette.ColorRole.HighlightedText, "on_accent"),
        (QPalette.ColorRole.PlaceholderText, "muted"),
        (QPalette.ColorRole.Link, "accent"),
    ):
        palette.setColor(role, QColor(colors[token]))
    suffix = "_dark" if dark else ""
    arrows = {
        token: Path(__file__).with_name(f"{name}{suffix}.svg").as_posix()
        for token, name in (
            ("down_arrow", "combo_arrow"), ("up_arrow", "spin_up_arrow"),
            ("disabled_down", "down_arrow_disabled"), ("disabled_up", "spin_up_arrow_disabled"),
        )
    }
    return palette, STYLESHEET.substitute(colors, **arrows), QColor(colors["canvas"])
