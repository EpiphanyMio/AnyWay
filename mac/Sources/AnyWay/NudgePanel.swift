import AppKit
import SwiftUI

struct NudgeKeys {
    enum Direction { case up, down, left, right }
    private(set) var held = [UInt16: Direction]()
    private var last = -Double.infinity

    static func direction(_ key: UInt16) -> Direction? {
        switch key {
        case 13, 126: return .up     // W and up
        case 1, 125: return .down   // S and down
        case 0, 123: return .left   // A and left
        case 2, 124: return .right  // D and right
        default: return nil
        }
    }

    mutating func press(_ key: UInt16) { held[key] = Self.direction(key) }
    mutating func release(_ key: UInt16) { held[key] = nil }
    mutating func clear() { held.removeAll() }

    mutating func next(at now: TimeInterval, step: Double, fast: Bool) -> (east: Double, north: Double)? {
        guard now - last >= 0.2, (0.1...100).contains(step) else { return nil }
        let directions = Set(held.values)
        let east = (directions.contains(.right) ? 1.0 : 0) - (directions.contains(.left) ? 1.0 : 0)
        let north = (directions.contains(.up) ? 1.0 : 0) - (directions.contains(.down) ? 1.0 : 0)
        let magnitude = hypot(east, north)
        guard magnitude > 0 else { return nil }
        last = now
        let scale = step * (fast ? 5 : 1) / magnitude
        return (east * scale, north * scale)
    }
}

final class NudgeKeyView: NSView {
    var enabled = false
    var step = 1.0
    var busy = false
    var send: ((Double, Double) -> Void)?
    private var keys = NudgeKeys()
    private var timer: Timer?
    private var fast = false
    override var acceptsFirstResponder: Bool { enabled }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(reset),
                name: NSWindow.didResignKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(reset),
                name: NSWindow.didBecomeKeyNotification, object: window)
        } else { reset() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("控制区"))
        setAccessibilityHelp(L("点击此处聚焦，然后按 WASD 或方向键。按住 Shift 加速 5 倍。"))
    }

    override func mouseDown(with event: NSEvent) {
        if enabled { window?.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return enabled
    }

    override func resignFirstResponder() -> Bool { reset(); return true }

    @objc func reset() {
        keys.clear()
        fast = false
        timer?.invalidate()
        timer = nil
        needsDisplay = true
    }

    private var active: Bool { enabled && window?.firstResponder === self && window?.isKeyWindow == true }

    override func keyDown(with event: NSEvent) {
        guard active, NudgeKeys.direction(event.keyCode) != nil,
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        if event.isARepeat { return }
        keys.press(event.keyCode)
        fast = event.modifierFlags.contains(.shift)
        if timer == nil {
            timer = Timer.scheduledTimer(timeInterval: 0.04, target: self,
                                         selector: #selector(tick), userInfo: nil, repeats: true)
        }
        tick()
    }

    override func keyUp(with event: NSEvent) {
        guard active, NudgeKeys.direction(event.keyCode) != nil else { super.keyUp(with: event); return }
        keys.release(event.keyCode)
        if keys.held.isEmpty { reset() }
    }

    override func flagsChanged(with event: NSEvent) {
        if !event.modifierFlags.intersection([.command, .option, .control]).isEmpty { reset() }
        fast = event.modifierFlags.contains(.shift)
    }

    @objc private func tick() {
        guard active else { reset(); return }
        if !busy, let delta = keys.next(at: ProcessInfo.processInfo.systemUptime, step: step, fast: fast) {
            send?(delta.east, delta.north)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rounded = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
        (active ? NSColor.systemIndigo : .separatorColor).setStroke()
        rounded.lineWidth = active ? 3 : 1
        rounded.stroke()
        let text = (active ? L("已启用 · WASD / ↑ ↓ ← →") : L("控制区")) as NSString
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium),
                                                   .foregroundColor: NSColor.labelColor]
        let size = text.size(withAttributes: style)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: style)
    }
}

private struct KeyPad: NSViewRepresentable {
    var enabled: Bool
    var step: Double
    var busy: Bool
    var send: (Double, Double) -> Void
    func makeNSView(context: Context) -> NudgeKeyView { NudgeKeyView() }
    func updateNSView(_ view: NudgeKeyView, context: Context) {
        let activate = !view.enabled && enabled
        view.enabled = enabled
        view.busy = busy
        view.step = step
        view.send = send
        if !enabled { view.reset() }
        if activate { DispatchQueue.main.async { if view.enabled { view.window?.makeFirstResponder(view) } } }
    }
    static func dismantleNSView(_ view: NudgeKeyView, coordinator: ()) { view.reset() }
}

struct NudgePanel: View {
    @ObservedObject var controller: SimulatorController
    @Binding var latitude: String
    @Binding var longitude: String
    @Environment(\.dismiss) private var dismiss
    @State private var step = "1"
    @State private var enabled = false
    @State private var deviceID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("键盘微调"), systemImage: "keyboard").font(.title2.bold())
            if controller.selectedDevices.count == 1, let device = controller.selectedDevices.first, !controller.isRunning {
                Text(controller.deviceNames[device.id] ?? device.name).font(.headline)
                Text("\(latitude), \(longitude)").font(.body.monospacedDigit())
                HStack {
                    Text(L("步长（米）"))
                    TextField("0.1–100", text: $step).frame(width: 92)
                    Spacer()
                    Toggle(L("启用微调"), isOn: $enabled)
                        .disabled(!(0.1...100).contains(Double(step) ?? .nan))
                }
                KeyPad(enabled: enabled, step: Double(step) ?? 0, busy: controller.isBusy) { east, north in
                    guard enabled, !controller.isBusy, controller.selectedDevices.count == 1,
                          deviceID == controller.selectedDevices.first?.id else { enabled = false; return }
                    do {
                        let old = try RouteParser.coordinate(latitude: latitude, longitude: longitude)
                        let point = try old.moved(east: east, north: north)
                        controller.setPoint(point) { succeeded in
                            if succeeded {
                                latitude = String(point.latitude)
                                longitude = String(point.longitude)
                            } else { enabled = false }
                        }
                    } catch {
                        controller.status = error.localizedDescription
                        enabled = false
                    }
                }.frame(height: 86)
                Text(L("点击此处聚焦，然后按 WASD 或方向键。按住 Shift 加速 5 倍。"))
                Text(L("微调从单点坐标开始，仅控制一台设备。离开控制区后停止连续发送。")).font(.callout)
                Text(controller.status).foregroundStyle(.secondary).lineLimit(3)
            } else {
                Text(L("请停止回放并选择一台设备。"))
            }
            HStack {
                Spacer()
                Button(L("完成")) { enabled = false; dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22).frame(width: 468)
        .onAppear { deviceID = controller.selectedDevices.first?.id ?? "" }
        .onDisappear { enabled = false }
    }
}
