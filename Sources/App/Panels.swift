import AppKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            switch state.screen {
            case .main: MainPanel()
            case .picker: PickerPanel(store: state.store, ui: state.picker)
            }
        }
        .frame(width: 320)
        .background(Theme.bg)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Main panel

struct MainPanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Hairline()
            VStack(alignment: .leading, spacing: 16) {
                output
                correction
            }
            .padding(14)
            Hairline()
            footer
        }
    }

    private var header: some View {
        HStack {
            Text("TRUEOUT")
                .font(Theme.mono(11, .semibold))
                .tracking(2.6)
                .foregroundColor(Theme.text)
            Spacer()
            PowerSwitch(on: $state.enabled, live: state.running)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var output: some View {
        VStack(alignment: .leading, spacing: 5) {
            Caps("OUTPUT")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(state.device?.name ?? "No output device")
                    .font(Theme.sans(14, .medium))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if let d = state.device {
                    Text(d.sampleRate > 0
                         ? "\(d.transport) · \(String(format: "%g", d.sampleRate / 1000))k"
                         : d.transport)
                        .font(Theme.mono(9.5))
                        .foregroundColor(Theme.dim)
                        .fixedSize()
                }
            }
        }
    }

    private var correction: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Caps("CORRECTION")
                Spacer()
                if state.device != nil {
                    TextAction(state.profile == nil ? "choose" : "change") { state.openPicker() }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                if let p = state.profile {
                    Text(p.name)
                        .font(Theme.sans(14, .medium))
                        .foregroundColor(Theme.text)
                        .lineLimit(1)
                    Text("\(p.source) · \(p.category)")
                        .font(Theme.mono(9.5))
                        .foregroundColor(Theme.dim)
                        .lineLimit(1)
                } else {
                    Text("None for this output")
                        .font(Theme.sans(14, .medium))
                        .foregroundColor(Theme.dim)
                    Text(state.device?.isPersonalListening == false
                         ? "The database covers headphones and IEMs. Speaker profiles come next."
                         : "Pick your model from 8,850 measured headphones and IEMs.")
                        .font(Theme.sans(11))
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ResponseGraph(profile: state.profile, live: state.running && !state.comparing)
                .frame(height: 118)
                .padding(.top, 2)

            if let p = state.profile {
                HStack(alignment: .bottom, spacing: 18) {
                    Readout(label: "PREAMP", value: Theme.dB(min(p.preampDB, 0)))
                    Readout(label: "BANDS", value: "\(min(p.filters.count, 16))")
                    Spacer()
                    CompareSwitch(comparing: $state.comparing, enabled: state.running)
                }
            }

            if let error = state.errorText {
                Notice(text: error, tone: Theme.fault,
                       action: ("Privacy settings", state.openAudioCapturePrivacy))
            } else if state.running && state.showSilenceHint {
                Notice(text: "Silent after switching on? Allow TrueOut to record system audio.",
                       tone: Theme.faint,
                       action: ("Open", state.openAudioCapturePrivacy))
            }
        }
    }

    private var footer: some View {
        HStack {
            Toggle(isOn: $state.launchAtLogin) {
                Text("Launch at login").font(Theme.sans(11)).foregroundColor(Theme.dim)
            }
            .toggleStyle(.checkbox)
            Spacer()
            Button { NSApp.terminate(nil) } label: {
                HStack(spacing: 6) {
                    Text("Quit").font(Theme.sans(11)).foregroundColor(Theme.dim)
                    Text("⌘Q").font(Theme.mono(9.5)).foregroundColor(Theme.faint)
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct PowerSwitch: View {
    @Binding var on: Bool
    let live: Bool

    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(live ? Theme.signal : (on ? Theme.dim : Theme.faint.opacity(0.6)))
                    .frame(width: 6, height: 6)
                    .shadow(color: live ? Theme.signal.opacity(0.7) : .clear, radius: 3)
                Text(on ? "ON" : "OFF")
                    .font(Theme.mono(10, .semibold))
                    .tracking(1.2)
                    .foregroundColor(on ? Theme.text : Theme.dim)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Turn correction off" : "Turn correction on")
    }
}

struct CompareSwitch: View {
    @Binding var comparing: Bool
    let enabled: Bool

    var body: some View {
        HStack(spacing: 0) {
            cell("EQ", selected: !comparing) { comparing = false }
            Rectangle().fill(Theme.line).frame(width: 1)
            cell("RAW", selected: comparing) { comparing = true }
        }
        .fixedSize()
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line, lineWidth: 1))
        .opacity(enabled ? 1 : 0.4)
        .disabled(!enabled)
        .help("Compare corrected and uncorrected sound")
    }

    private func cell(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.mono(9.5, .semibold))
                .tracking(1)
                .foregroundColor(selected ? Theme.signal : Theme.dim)
                .frame(width: 38, height: 20)
                .background(selected ? Theme.surface : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Readout: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Caps(label, color: Theme.faint)
            Text(value).font(Theme.mono(12, .medium)).foregroundColor(Theme.text)
        }
    }
}

struct Notice: View {
    let text: String
    let tone: Color
    let action: (String, () -> Void)

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Rectangle().fill(tone).frame(width: 2, height: 10)
            Text(text)
                .font(Theme.sans(10.5))
                .foregroundColor(tone == Theme.faint ? Theme.dim : tone)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            TextAction(action.0, action: action.1)
        }
    }
}

// MARK: - Profile picker

struct PickerPanel: View {
    /// OPRA's attribution logo (black on transparent), drawn as a template so it follows the theme.
    private static let opraLogo: NSImage? = Bundle.main.url(forResource: "opra-logo", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    @EnvironmentObject var state: AppState
    @ObservedObject var store: ProfileStore
    @ObservedObject var ui: PickerUI

    var body: some View {
        let query = ui.query
        let results = store.loaded ? store.search(query) : []

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TextAction("← back") { state.closePicker() }
                Spacer()
                Caps(store.loaded ? "\(store.profiles.count.formatted()) PROFILES" : "LOADING")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(Theme.faint)
                TextField("", text: $ui.query,
                          prompt: Text("Model name").foregroundColor(Theme.faint))
                    .textFieldStyle(.plain)
                    .font(Theme.sans(13))
                    .foregroundColor(Theme.text)
                if !query.isEmpty {
                    Button { ui.query = "" } label: {
                        Text("clear").font(Theme.mono(9.5)).foregroundColor(Theme.dim)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(.horizontal, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if state.profile != nil {
                        row(title: "No correction", detail: "Remove the profile from this output",
                            id: "__none", current: false) { state.choose(nil) }
                        Hairline().padding(.leading, 14)
                    }
                    if store.loaded && results.isEmpty {
                        Text("Nothing matches “\(query)”. Try fewer words or just the model number.")
                            .font(Theme.sans(11))
                            .foregroundColor(Theme.dim)
                            .padding(14)
                    }
                    ForEach(results) { p in
                        row(title: p.name, detail: "\(p.source) · \(p.category)",
                            id: p.id, current: p.id == state.profile?.id) { state.choose(p) }
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(height: 300)

            Hairline()
            VStack(alignment: .leading, spacing: 7) {
                Text("Measurements from the AutoEq project (MIT): oratory1990, crinacle, Rtings, Innerfidelity and other reviewers.")
                    .font(Theme.sans(9.5))
                    .foregroundColor(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 8) {
                    if let logo = Self.opraLogo {
                        Image(nsImage: logo)
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 12)
                            .foregroundColor(Theme.dim)
                            .padding(.top, 1)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Presets marked “via OPRA” come from OPRA, an open, community-maintained directory of headphone EQ (CC BY-SA 4.0).")
                            .font(Theme.sans(9.5))
                            .foregroundColor(Theme.faint)
                            .fixedSize(horizontal: false, vertical: true)
                        TextAction("more info or contribute →") {
                            NSWorkspace.shared.open(URL(string: "https://github.com/opra-project/OPRA")!)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .onDisappear { state.pickerDisappeared() }
        .onAppear {
            state.pickerAppeared()
            if let d = state.device, d.isPersonalListening, state.profile == nil, ui.query.isEmpty {
                ui.query = d.modelGuess
            }
        }
    }

    private func row(title: String, detail: String, id: String, current: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Rectangle()
                    .fill(current ? Theme.signal : Color.clear)
                    .frame(width: 2, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.sans(12.5))
                        .foregroundColor(Theme.text)
                        .lineLimit(1)
                    Text(detail)
                        .font(Theme.mono(9))
                        .foregroundColor(Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if current { Caps("ACTIVE", color: Theme.signal) }
            }
            .padding(.leading, 12)
            .padding(.trailing, 14)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ui.hovered == id ? Theme.surface : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { ui.hovered = id } else if ui.hovered == id { ui.hovered = nil }
        }
    }
}

/// Picker view state, kept in a plain ObservableObject. SwiftUI's @State is a compiler
/// macro whose plugin ships only with full Xcode, and this project builds with the
/// command-line tools alone.
final class PickerUI: ObservableObject {
    @Published var query = ""
    @Published var hovered: String?
}
