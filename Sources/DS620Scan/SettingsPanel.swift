import ScanCore
import SwiftUI

struct SettingsPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var info: DeviceInfo?
    @State private var newName = ""
    @State private var newKind = PageKind.document
    @State private var naming = false

    var body: some View {
        @Bindable var m = model
        VStack(spacing: 12) {
            Picker("", selection: $tab) {
                Text("Image").tag(0); Text("Paper").tag(1); Text("Options").tag(2); Text("Information").tag(3)
            }.pickerStyle(.segmented).labelsHidden().tint(Theme.purple)
            ScrollView {
                switch tab {
                case 0: image($m.settings)
                case 1: paper($m.settings)
                case 2: options($m.settings)
                default: information
                }
            }.frame(maxWidth: .infinity).frame(height: 400).formStyle(.columns).scrollIndicators(.hidden)
            templateRow
            HStack {
                Button("Default") { model.resetSettings() }.buttonStyle(GlassButton())
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(GlassButton(prominent: true))
            }
        }
        .padding(16).frame(width: 440).themedSurface()
        .onChange(of: model.settings) { _, _ in model.settings.clamp(); model.applyToneToPreview() }
    }

    /// Template picker with save-as-new, update and delete, visible on every tab.
    var templateRow: some View {
        HStack {
            Picker("Template", selection: Binding(get: { model.profileID }, set: { model.select(profile: $0) })) {
                ForEach(model.allProfiles) { Text($0.name).tag($0.id) }
            }
            if !model.profile.isBuiltIn {
                Button("Update") { model.updateCurrentProfile() }.disabled(!model.settingsModified)
                    .help("Save the current settings into “\(model.profile.name)”")
            }
            Button("Save as…") { newName = ""; newKind = model.profile.kind; naming = true }
                .help("Save the current settings as a new template")
            Button { model.deleteCurrentProfile() } label: { Image(systemName: "trash") }
                .disabled(model.profile.isBuiltIn).help("Delete this template")
        }
        .alert("Save template", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { model.saveProfile(named: n, kind: newKind) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Saves the current settings so you can pick them again from the profile bar.") }
    }

    func image(_ s: Binding<ScanSettings>) -> some View {
        Form {
            Picker("Scan mode", selection: s.mode) { Text("Color").tag(ColorMode.color); Text("Gray").tag(ColorMode.gray); Text("Black & White").tag(ColorMode.bw) }
            Slider(value: Binding(get: { Double(s.wrappedValue.brightness) }, set: { s.wrappedValue.brightness = Int($0) }), in: -100...100) { Text("Brightness \(s.wrappedValue.brightness)") }
            Slider(value: Binding(get: { Double(s.wrappedValue.contrast) }, set: { s.wrappedValue.contrast = Int($0) }), in: -100...100) { Text("Contrast \(s.wrappedValue.contrast)") }
            Slider(value: Binding(get: { Double(s.wrappedValue.sharpness) }, set: { s.wrappedValue.sharpness = Int($0) }), in: 0...100) { Text("Sharpness \(s.wrappedValue.sharpness)") }
            Picker("Resolution", selection: s.dpi) { ForEach(ScanSettings.dpiChoices, id: \.self) { Text("\($0) dpi").tag($0) } }
            TextField("Custom dpi", value: s.dpi, format: .number)
            Picker("Drop out colour", selection: s.dropout) {
                Text("None").tag(Dropout.none); Text("Red").tag(Dropout.red); Text("Green").tag(Dropout.green); Text("Blue").tag(Dropout.blue)
            }
            Picker("Invert", selection: s.invert) { Text("Black on White").tag(InvertMode.blackOnWhite); Text("White on Black").tag(InvertMode.whiteOnBlack) }
            Picker("Page size", selection: s.pageSize) { ForEach(PageSize.all) { Text($0.name).tag($0) } }
            if model.profile.kind == .idCard {
                Picker("ID sides", selection: s.idBothSides) { Text("Both sides").tag(true); Text("Front only").tag(false) }.pickerStyle(.segmented)
                Toggle("ID real size on page", isOn: s.idRealSize).help("Place front and back at true size on a page. Save at the scan dpi.")
                if s.wrappedValue.idRealSize {
                    Picker("Page", selection: s.idPaper) { ForEach(IDPaper.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                }
            }
            Toggle("Auto-crop", isOn: s.autoCrop); Toggle("Auto-rotate (straighten)", isOn: s.deskew)
            Toggle("Skip blank pages", isOn: s.skipBlank).disabled(s.wrappedValue.bothSides); Toggle("OCR (searchable PDF)", isOn: s.ocr)
            Toggle("Both sides (manual flip)", isOn: s.bothSides).help("Scan fronts, flip the stack, scan backs")
            HStack {
                Button("Apply to selected") { model.batch.applyTone(model.batch.selection, from: model.settings) }
                    .disabled(model.batch.selection.isEmpty)
                Button("Apply to all") { model.batch.applyTone(from: model.settings) }.disabled(model.batch.pages.isEmpty)
            }
        }
    }

    /// Length field stored in inches, shown in the chosen unit.
    private func field(_ label: String, unit: LengthUnit, _ get: @escaping () -> Double, _ set: @escaping (Double) -> Void, off: Bool) -> some View {
        let k = unit.perInch
        return TextField(label, value: Binding(get: { (get() * k * 100).rounded() / 100 }, set: { set($0 / k) }), format: .number).disabled(off)
    }

    func paper(_ s: Binding<ScanSettings>) -> some View {
        let custom = s.wrappedValue.pageSize.id == PageSize.custom.id
        let auto = s.wrappedValue.pageSize.id == PageSize.automatic.id
        return Form {
            Picker("Page size", selection: s.pageSize) { ForEach(PageSize.all) { Text($0.name).tag($0) } }
            Picker("Unit", selection: s.unit) { ForEach(LengthUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            Picker("Orientation", selection: s.landscape) { Text("Portrait").tag(false); Text("Landscape").tag(true) }.disabled(auto)
            field("X offset", unit: s.wrappedValue.unit, { s.wrappedValue.xOffset }, { s.wrappedValue.xOffset = $0 }, off: auto)
            field("Y offset", unit: s.wrappedValue.unit, { s.wrappedValue.yOffset }, { s.wrappedValue.yOffset = $0 }, off: auto)
            field("Width", unit: s.wrappedValue.unit, { s.wrappedValue.pageSize.width }, { s.wrappedValue.pageSize.width = $0 }, off: !custom)
            field("Length", unit: s.wrappedValue.unit, { s.wrappedValue.pageSize.length }, { s.wrappedValue.pageSize.length = $0 }, off: !custom)
        }
    }

    func options(_ s: Binding<ScanSettings>) -> some View {
        Form {
            Picker("Rotation", selection: s.rotation) { ForEach([0, 90, 180, 270], id: \.self) { Text($0 == 0 ? "None" : "\($0)°").tag($0) } }
            Toggle("Mirror", isOn: s.mirror)
            Stepper("Transport timeout: \(s.wrappedValue.timeoutSeconds) s", value: s.timeoutSeconds, in: 5...300)
            Button("Calibrate…") { Task { await model.calibrate() } }
        }
    }

    var information: some View {
        Form {
            LabeledContent("Model", value: info?.model ?? "-"); LabeledContent("Serial", value: info?.serial ?? "-")
            LabeledContent("Version", value: info?.version ?? "-"); LabeledContent("I/O driver", value: info?.ioDriverVersion ?? "-")
            LabeledContent("Firmware", value: info?.firmwareVersion ?? "-"); LabeledContent("Language", value: info?.language ?? "-")
        }.task { info = await model.deviceInfo() }
    }
}
