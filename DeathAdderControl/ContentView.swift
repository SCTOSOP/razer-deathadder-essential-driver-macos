import AppKit
import SwiftUI
import RazerKit

struct ContentView: View {
    @Environment(MouseModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()
            Divider()
            Group {
                switch model.connection {
                case .searching:
                    PlaceholderView(
                        symbol: "cable.connector",
                        title: String(localized: "Waiting for Mouse"),
                        detail: String(localized: "Plug in a Razer DeathAdder Essential (USB 1532:0098) and it will connect automatically."),
                        showsProgress: true
                    )
                case .permissionNeeded:
                    PermissionView()
                case .failed(let reason):
                    PlaceholderView(symbol: "exclamationmark.triangle", title: String(localized: "Can’t Open Device"), detail: reason) {
                        Button("Retry") { Task { await model.connect() } }
                    }
                case .connected:
                    SettingsForm()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            MessageBar()
        }
        .frame(minWidth: 570, minHeight: 560)
    }
}

// MARK: - 顶栏

private struct HeaderView: View {
    @Environment(MouseModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 28))
                .foregroundStyle(.green)
                .frame(width: 44, height: 44)
                .background(.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Razer DeathAdder Essential").font(.headline)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.busy {
                ProgressView().controlSize(.small)
            }
            if model.connection == .connected {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Reload Device State")
                .disabled(model.busy)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var subtitle: String {
        switch model.connection {
        case .searching: String(localized: "Not Connected")
        case .permissionNeeded: String(localized: "Detected, waiting for permission")
        case .failed: String(localized: "Connection Failed")
        case .connected:
            if let info = model.info {
                String(localized: "Connected") + " · " + String(localized: "Firmware \(info.firmware)")
            } else {
                String(localized: "Connected")
            }
        }
    }
}

// MARK: - 设置

private struct SettingsForm: View {
    @Environment(MouseModel.self) private var model
    @State private var page: Page = .performance
    @State private var editing: UInt8?
    @State private var confirmRestore = false
    @State private var rawCommand = ""
    @State private var rawOutput = ""

    private enum Page {
        case performance, buttons, diagnostics
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings", selection: $page) {
                Text("Performance").tag(Page.performance)
                Text("Button Mapping").tag(Page.buttons)
                Text("Diagnostics").tag(Page.diagnostics)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 4)

            Form {
                switch page {
                case .performance:
                    Section { SensitivityPanel() }
                    pollingSection
                case .buttons:
                    if let info = model.info, info.mode != DeviceMode.normal.rawValue {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Device is in \(info.modeName) mode", systemImage: "exclamationmark.triangle")
                                    .font(.headline)
                                Text("In this mode the firmware ignores the on-board button mapping (usually Synapse on Windows switched it). Mappings take effect after switching back to Normal mode.")
                                    .font(.callout).foregroundStyle(.secondary)
                                Button("Switch to Normal") { Task { await model.switchToNormalMode() } }
                            }
                        }
                    }
                    buttonSection
                case .diagnostics:
                    if let info = model.info {
                        LabeledContent("Device Details") {
                            Text("Firmware \(info.firmware) · \(info.serial) · \(info.modeName) mode")
                                .textSelection(.enabled)
                        }
                    }
                    advancedSection
                }
            }
            .formStyle(.grouped)
            .disabled(model.busy)
        }
    }

    private var pollingSection: some View {
        Section("Polling Rate") {
            let rates = PollingRate.common + (model.pollingRate.map { PollingRate.common.contains($0) ? [] : [$0] } ?? [])
            Picker("Polling Rate", selection: Binding(
                get: { model.pollingRate ?? PollingRate(code: 1) },
                set: { rate in Task { await model.applyPollingRate(rate) } }
            )) {
                ForEach(rates.sorted { $0.hertz < $1.hertz }) { rate in
                    Text("\(rate.hertz) Hz").tag(rate)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var buttonSection: some View {
        Section {
            ForEach(model.buttons) { slot in
                LabeledContent(slot.name) {
                    HStack {
                        Text(slot.action?.displayName ?? String(localized: "Not Read"))
                            .foregroundStyle(slot.action == .off ? .secondary : .primary)
                        Button("Change…") { editing = slot.id }
                            .popover(isPresented: Binding(
                                get: { editing == slot.id },
                                set: { if !$0 { editing = nil } }
                            ), arrowEdge: .trailing) {
                                ButtonEditor(slot: slot) { action in
                                    editing = nil
                                    if let action {
                                        Task { await model.assign(action, to: slot.id) }
                                    }
                                }
                            }
                    }
                }
            }
        } header: {
            Text("Button Mapping")
        } footer: {
            HStack {
                Text("Mappings are saved to the mouse’s on-board memory and work on any computer.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Restore Factory Mapping…") { confirmRestore = true }
                    .confirmationDialog("Restore all buttons to the factory mapping?", isPresented: $confirmRestore) {
                        Button("Restore", role: .destructive) { Task { await model.restoreDefaults() } }
                    } message: {
                        Text("In the factory mapping, the two side buttons are mouse buttons 4 / 5 (Back / Forward).")
                    }
            }
        }
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup("Debug Commands") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("class id size [args...], e.g. 0x00 0x81 2", text: $rawCommand)
                            .font(.system(.body, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(sendRaw)
                        Button("Send", action: sendRaw)
                            .disabled(rawCommand.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if !rawOutput.isEmpty {
                        Text(rawOutput)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    private func sendRaw() {
        let line = rawCommand
        Task { rawOutput = await model.sendRaw(line) }
    }
}

private struct SensitivityPanel: View {
    @Environment(MouseModel.self) private var model
    @State private var draft = ""

    private let range = DeathAdder.dpiRange
    private let step = DeathAdder.dpiStep
    private let signal = Color(red: 0.69, green: 0.88, blue: 0.48)

    private var target: Int? {
        guard let value = Int(draft), range.contains(value), value.isMultiple(of: step) else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            readout
            if let stages = model.stages, !stages.values.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("DPI Stages").font(.headline)
                    HStack(spacing: 8) {
                        ForEach(Array(stages.values.enumerated()), id: \.offset) { index, value in
                            let selected = stages.active == index + 1 && value == model.dpi
                            Button {
                                Task {
                                    await model.selectStage(index + 1)
                                    syncDraft()
                                }
                            } label: {
                                Text(value, format: .number.grouping(.never))
                                    .monospacedDigit()
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .fontWeight(selected ? .bold : .regular)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("Custom DPI").font(.headline)
                HStack(spacing: 12) {
                    TextField("Custom DPI", text: $draft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .frame(width: 80)
                        .onSubmit(apply)
                    Slider(value: Binding(
                        get: { Double(target ?? model.dpi ?? range.lowerBound) },
                        set: { draft = String(Int($0)) }
                    ), in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step)) {
                        Text("Custom DPI")
                    }
                    .labelsHidden()
                    Button("Apply", action: apply)
                        .buttonStyle(.borderedProminent)
                        .disabled(target == nil || target == model.dpi)
                }
                Text("200–6400 DPI in steps of 100")
                    .font(.caption)
                    .foregroundStyle(target == nil && !draft.isEmpty ? Color.red : Color.secondary)
            }
        }
        .padding(.vertical, 8)
        .onChange(of: model.dpi, initial: true) { syncDraft() }
    }

    private var readout: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Current DPI")
                .font(.system(.subheadline, design: .monospaced, weight: .medium))
                .foregroundStyle(signal)
            Text(model.dpi.map(String.init) ?? "—")
                .font(.system(size: 64, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .accessibilityLabel(model.dpi.map { "\($0) DPI" } ?? String(localized: "Not Read"))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .trailing) {
            Canvas { context, size in
                for x in stride(from: size.width / 2, to: size.width - 12, by: 12) {
                    let major = Int(x / 12).isMultiple(of: 4)
                    let height: CGFloat = major ? 32 : 14
                    let line = Path(CGRect(x: x, y: size.height / 2 - height / 2, width: 1, height: height))
                    context.fill(line, with: .color(signal.opacity(major ? 0.35 : 0.18)))
                }
            }
            .accessibilityHidden(true)
        }
        .background(Color(red: 0.075, green: 0.12, blue: 0.10))
        .clipShape(.rect(cornerRadius: 11))
    }

    private func syncDraft() {
        draft = model.dpi.map(String.init) ?? ""
    }

    private func apply() {
        guard let target, target != model.dpi else { return }
        Task { await model.applyDPI(target) }
    }
}

// MARK: - 按键编辑

private struct ButtonEditor: View {
    let slot: MouseModel.ButtonSlot
    let onFinish: (ButtonAction?) -> Void

    private enum Kind: Hashable { case mouse, key, off }

    @State private var kind: Kind = .mouse
    @State private var mouseCode: UInt8 = 1
    @State private var modifiers: KeyModifiers = []
    @State private var usage: UInt8 = 0x04
    @State private var recording = false
    @State private var monitor: Any?

    private var result: ButtonAction {
        switch kind {
        case .mouse: .mouseButton(mouseCode)
        case .key: .key(modifiers: modifiers, usage: usage)
        case .off: .off
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Configure “\(slot.name)”").font(.headline)

            Picker("Type", selection: $kind) {
                Text("Mouse Button").tag(Kind.mouse)
                Text("Keyboard Key").tag(Kind.key)
                Text("Disabled").tag(Kind.off)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch kind {
            case .mouse:
                Picker("Output", selection: $mouseCode) {
                    ForEach(MouseButtonCode.selectable, id: \.self) { code in
                        Text(MouseButtonCode.name(code)).tag(code)
                    }
                }
            case .key:
                keyEditor
            case .off:
                Text("Pressing this button produces no output.")
                    .foregroundStyle(.secondary)
            }

            if slot.id == 1 && result != .mouseButton(1) {
                Label("After remapping the left button, you’ll need a trackpad or another mouse to change it back.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            HStack {
                Text(result.displayName).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { onFinish(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") { onFinish(result) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(recording)
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear(perform: loadCurrent)
        .onDisappear(perform: stopRecording)
    }

    private var keyEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                modifierToggle("⌃ Control", .leftControl)
                modifierToggle("⌥ Option", .leftOption)
                modifierToggle("⇧ Shift", .leftShift)
                modifierToggle("⌘ Command", .leftCommand)
            }
            Picker("Key", selection: $usage) {
                ForEach(HIDKeyboard.groups) { group in
                    Section(group.title) {
                        ForEach(group.keys) { key in
                            Text(key.name).tag(key.usage)
                        }
                    }
                }
                if !HIDKeyboard.groups.contains(where: { $0.keys.contains { $0.usage == usage } }) {
                    Text(HIDKeyboard.name(usage)).tag(usage)
                }
            }
            Button {
                recording ? stopRecording() : startRecording()
            } label: {
                Label(recording ? "Press the key combination to record…" : "Record Keys", systemImage: recording ? "record.circle.fill" : "keyboard")
            }
            .tint(recording ? .red : nil)
        }
    }

    private func modifierToggle(_ title: String, _ flag: KeyModifiers) -> some View {
        Toggle(title, isOn: Binding(
            get: { modifiers.contains(flag) },
            set: { on in
                if on { modifiers.insert(flag) } else { modifiers.remove(flag) }
            }
        ))
        .toggleStyle(.button)
    }

    private func loadCurrent() {
        switch slot.action {
        case .mouseButton(let code)?:
            kind = .mouse
            mouseCode = code
        case .key(let mods, let u)?:
            kind = .key
            modifiers = mods
            usage = u
        case .off?:
            kind = .off
        default:
            kind = .mouse
            mouseCode = slot.id <= 5 ? slot.id : 1
        }
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let hid = HIDKeyboard.usage(forMacKeyCode: event.keyCode) else { return nil }
            var mods: KeyModifiers = []
            let flags = event.modifierFlags
            if flags.contains(.control) { mods.insert(.leftControl) }
            if flags.contains(.option) { mods.insert(.leftOption) }
            if flags.contains(.shift) { mods.insert(.leftShift) }
            if flags.contains(.command) { mods.insert(.leftCommand) }
            modifiers = mods
            usage = hid
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

// MARK: - 占位与权限

private struct PlaceholderView<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String
    var showsProgress = false
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(detail)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
            if showsProgress { ProgressView().controlSize(.small) }
            actions()
        }
        .padding(32)
    }
}

extension PlaceholderView where Actions == EmptyView {
    init(symbol: String, title: String, detail: String, showsProgress: Bool = false) {
        self.init(symbol: symbol, title: title, detail: detail, showsProgress: showsProgress) { EmptyView() }
    }
}

private struct PermissionView: View {
    @Environment(MouseModel.self) private var model

    var body: some View {
        PlaceholderView(
            symbol: "lock.shield",
            title: String(localized: "Input Monitoring Permission Required"),
            detail: String(localized: "macOS requires permission before the mouse’s configuration reports can be read or written. Allow DeathAdder Control in System Settings → Privacy & Security → Input Monitoring, then relaunch the app.")
        ) {
            HStack {
                Button("Request Access") { model.requestPermission() }
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Relaunch") { relaunch() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .onAppear { model.requestPermission() }
    }

    private func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

// MARK: - 项目链接

enum Project {
    static let repository = URL(string: "https://github.com/SCTOSOP/razer-deathadder-essential-driver-macos")!
    static let upstream = URL(string: "https://github.com/FlintyLemming/razer-deathadder-essential-driver-macos")!
}

private struct MessageBar: View {
    @Environment(MouseModel.self) private var model

    var body: some View {
        if let message = model.message {
            HStack(spacing: 8) {
                Image(systemName: model.messageIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                    .foregroundStyle(model.messageIsError ? .red : .green)
                Text(message).lineLimit(2)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.bar)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
