import SwiftUI

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()

    var body: some View {
        TabView {
            GeneralSettingsView(viewModel: viewModel)
                .tabItem {
                    Label("settings.tab.general", systemImage: "gear")
                }

            HotkeySettingsView(viewModel: viewModel)
                .tabItem {
                    Label("settings.tab.shortcuts", systemImage: "keyboard")
                }
        }
        .frame(minWidth: 480, minHeight: 460)
    }
}

struct GeneralSettingsView: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("settings.save_path", text: $viewModel.savePath)
                        .textFieldStyle(.roundedBorder)

                    Button("settings.choose") {
                        viewModel.selectSaveDirectory()
                    }
                }

                Toggle("settings.copy_to_clipboard", isOn: $viewModel.copyToClipboard)

                Toggle("settings.launch_at_login", isOn: $viewModel.launchAtLogin)

                HStack {
                    Text("settings.timer_seconds")
                    Stepper(value: $viewModel.timerSeconds, in: 1...10) {
                        let format = NSLocalizedString("settings.timer_seconds_value_format", comment: "")
                        Text(String.localizedStringWithFormat(format, viewModel.timerSeconds))
                            .monospacedDigit()
                    }
                }
            }

            Section("settings.output_section") {
                Picker("settings.image_format", selection: $viewModel.imageFormat) {
                    ForEach(ImageFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .accessibilityIdentifier("settings.imageFormat")

                if viewModel.imageFormat.usesQuality {
                    HStack {
                        Text("settings.image_quality")
                        Slider(value: $viewModel.imageQuality, in: 0.3...1.0, step: 0.05)
                            .accessibilityIdentifier("settings.imageQuality")
                        Text(verbatim: "\(Int((viewModel.imageQuality * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    TextField("settings.filename_template", text: $viewModel.filenameTemplate)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("settings.filenameTemplate")
                    Text("settings.filename_template_help")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(verbatim: viewModel.filenamePreview)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                        .accessibilityIdentifier("settings.filenamePreview")
                }
            }

            Section("settings.recording_section") {
                Toggle("settings.record_system_audio", isOn: $viewModel.recordSystemAudio)
                    .accessibilityIdentifier("settings.recordSystemAudio")
                Toggle("settings.record_microphone", isOn: $viewModel.recordMicrophone)
                    .accessibilityIdentifier("settings.recordMicrophone")
                if viewModel.recordSystemAudio && viewModel.recordMicrophone {
                    Text("settings.record_audio_separate_tracks_help")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Toggle("settings.show_mouse_clicks", isOn: $viewModel.showMouseClicks)
                    .accessibilityIdentifier("settings.showMouseClicks")
            }

            Section("settings.gif_section") {
                Picker("settings.gif_frame_rate", selection: $viewModel.gifFrameRate) {
                    ForEach(AppSettings.gifFrameRates, id: \.self) { rate in
                        Text(String.localizedStringWithFormat(
                            NSLocalizedString("settings.gif_frame_rate_value_format", comment: ""), rate
                        )).tag(rate)
                    }
                }
                .accessibilityIdentifier("settings.gifFrameRate")

                Picker("settings.gif_max_width", selection: $viewModel.gifMaxWidth) {
                    ForEach(AppSettings.gifMaxWidths, id: \.self) { width in
                        if width == 0 {
                            Text("settings.gif_max_width_original").tag(width)
                        } else {
                            Text(verbatim: "\(width) px").tag(width)
                        }
                    }
                }
                .accessibilityIdentifier("settings.gifMaxWidth")
            }
        }
        .padding()
    }
}

struct HotkeySettingsView: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        Form {
            Section("settings.shortcuts_section") {
                ForEach($viewModel.hotkeyDrafts) { $draft in
                    HotkeyRow(draft: $draft)
                }

                Text("settings.key_example")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack {
                    Button("settings.update_hotkey") {
                        viewModel.updateHotkeys()
                    }
                    .buttonStyle(.borderedProminent)

                    if !viewModel.hotkeyStatus.isEmpty {
                        Text(viewModel.hotkeyStatus)
                            .foregroundColor(viewModel.hotkeyStatusIsError ? .red : .green)
                            .font(.caption)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

/// One shortcut row: action name, modifier checkboxes, and key field.
struct HotkeyRow: View {
    @Binding var draft: HotkeyDraft

    var body: some View {
        HStack(spacing: 12) {
            Text(draft.action.localizedName)
                .frame(minWidth: 140, alignment: .leading)

            Spacer()

            Toggle(isOn: $draft.useControl) { Text(verbatim: "⌃") }
                .toggleStyle(.checkbox)
                .help(Text("settings.modifier.control"))
            Toggle(isOn: $draft.useOption) { Text(verbatim: "⌥") }
                .toggleStyle(.checkbox)
                .help(Text("settings.modifier.option"))
            Toggle(isOn: $draft.useShift) { Text(verbatim: "⇧") }
                .toggleStyle(.checkbox)
                .help(Text("settings.modifier.shift"))
            Toggle(isOn: $draft.useCommand) { Text(verbatim: "⌘") }
                .toggleStyle(.checkbox)
                .help(Text("settings.modifier.command"))

            TextField("settings.key", text: $draft.key)
                .labelsHidden()
                .frame(width: 40)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
        }
    }
}

#Preview {
    SettingsView()
}
