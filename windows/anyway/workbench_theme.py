"""Appearance tokens and Qt control styles for the Windows workbench."""
from pathlib import Path
from string import Template

from PySide6.QtGui import QColor, QPalette


LIGHT = {
    "window": "#f1efeb", "surface": "#fffdfa", "inset": "#f8f6f2",
    "text": "#282521", "muted": "#625b53", "line": "#ded8ce", "control": "#bdb4a7",
    "accent": "#8a4b18", "accent_hover": "#743d13", "accent_pressed": "#5f3010",
    "on_accent": "#ffffff", "tint": "#f4e7d4", "hover": "#f2ede5", "focus": "#a05e20",
    "disabled": "#ebe7e1", "disabled_text": "#6d655b",
    "danger": "#963a3c", "danger_hover": "#f9e6e5", "canvas": "#ebe6de",
}
DARK = {
    "window": "#1c1b1a", "surface": "#272523", "inset": "#211f1d",
    "text": "#f5f0e9", "muted": "#c8beb1", "line": "#49423b", "control": "#786e62",
    "accent": "#efbb73", "accent_hover": "#ffd292", "accent_pressed": "#dca05a",
    "on_accent": "#2d1c0d", "tint": "#403326", "hover": "#37312b", "focus": "#efbb73",
    "disabled": "#322e29", "disabled_text": "#b3a89b",
    "danger": "#ffb4b2", "danger_hover": "#543332", "canvas": "#23201d",
}

STYLESHEET = Template("""
    QWidget {
        color: $text;
        font-family: "Segoe UI", "Microsoft YaHei UI", sans-serif;
        font-size: 13px;
    }
    QMainWindow, #centralRoot, QDialog { background: $window; }
    QLabel#appTitle { font-size: 24px; font-weight: 700; }
    QLabel#appSubtitle, QLabel#mutedLabel, QLabel#noticeLabel { color: $muted; font-size: 12px; }
    QLabel#sectionTitle { font-size: 15px; font-weight: 700; }
    QWidget#mapCard, QWidget#sectionCard, QWidget#inspector {
        background: $surface; border: 1px solid $line; border-radius: 12px;
    }
    QWidget#workspacePage { background: $window; }
    QWidget#simulationDock { border-top: 1px solid $line; background: $surface;
                             border-bottom-left-radius: 12px; border-bottom-right-radius: 12px; }
    QWidget#updateBanner, QLabel#statusLabel {
        background: $tint; border: 1px solid $line; border-radius: 9px;
    }
    QLabel#statusLabel { padding: 7px 11px; }
    QLabel#pointCount { color: $accent; background: $tint; border-radius: 11px;
                        padding: 4px 9px; font-weight: 600; }

    QLineEdit, QTextEdit, QComboBox, QSpinBox, QDoubleSpinBox, QListWidget {
        background: $inset; border: 1px solid $control; border-radius: 7px;
        padding: 6px 8px; selection-color: $text; selection-background-color: $tint;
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
        color: $text; background: $surface; border: 1px solid $control;
        border-radius: 7px; padding: 6px 10px; font-weight: 600;
    }
    QPushButton:hover, QToolButton:hover { background: $hover; }
    QPushButton:pressed, QToolButton:pressed, QToolButton:checked { background: $tint; }
    QPushButton#accentButton { background: $tint; color: $accent; border-color: $line; }
    QPushButton#accentButton:hover { background: $hover; border-color: $focus; }
    QPushButton#primaryButton { background: $accent; color: $on_accent; border-color: $accent; }
    QPushButton#primaryButton:hover { background: $accent_hover; }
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
    QTabWidget#workspaceTabs::pane { border: 0; border-top: 1px solid $line; }
    QTabBar::tab {
        color: $muted; background: $surface; padding: 7px 10px;
        border: 1px solid transparent; border-bottom: 2px solid transparent;
    }
    QTabBar::tab:selected { color: $accent; font-weight: 700; border-bottom-color: $accent; }
    QTabBar::tab:!selected:hover { background: $hover; color: $text; }
    QTabBar::tab:focus { border-color: $focus; }
    #workspaceTabs QTabBar::tab { padding: 9px 12px; }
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
