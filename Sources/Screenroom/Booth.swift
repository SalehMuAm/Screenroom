import SwiftUI

/// The projection booth: everything needed to make a capture, in one row.
struct Booth: View {
    @ObservedObject var model: AppModel

    static let height: CGFloat = 80

    var body: some View {
        HStack(spacing: 0) {
            if model.isRecording || model.capture.state == .stopping { running } else { controls }
        }
        .boothPanel()
        .onAppear { model.refreshRecordingStorage(); model.refreshMicrophones() }
    }

    @ViewBuilder private var controls: some View {
        Group {
            HStack(spacing: 18) {
                modeButton(.screenshot)
                modeButton(.recording)
            }
            Spacer(minLength: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 2) {
                    ForEach(CaptureSource.allCases) { source in
                        Button { model.source = source } label: { Label(source.title, systemImage: source.symbol) }
                            .buttonStyle(QuietButtonStyle(isOn: model.source == source))
                            .accessibilityAddTraits(model.source == source ? .isSelected : [])
                            .help(source.detail)
                    }
                    if model.mode == .recording { sound }
                }
                hint.font(.system(size: 12)).foregroundStyle(ScreenroomStyle.quietInk).lineLimit(1).padding(.leading, 7)
            }
            Spacer(minLength: 20)
            Button { if model.mode == .screenshot { model.takeScreenshot() } else { model.startRecording() } } label: {
                HStack(spacing: 10) {
                    Text(model.mode == .screenshot ? "Take screenshot" : "Start recording")
                    Text(verbatim: model.shortcuts[model.mode == .screenshot ? .screenshot : .recording].displayLabel).fontWeight(.regular)
                }
            }
            .buttonStyle(LampButtonStyle(height: 48))
            .help(model.mode == .screenshot ? Text("PNG · Original resolution") : Text("MP4 · Up to 4K · \(model.framesPerSecond) fps"))
        }
        .disabled(model.busy)
    }

    private func modeButton(_ kind: CaptureKind) -> some View {
        let isOn = model.mode == kind
        return Button { model.mode = kind } label: {
            Text(verbatim: kind.title).font(ScreenroomStyle.display(30))
                .foregroundStyle(isOn ? ScreenroomStyle.ink : ScreenroomStyle.quietInk.opacity(0.75))
                .fixedSize().frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var hint: some View {
        Group {
            if model.mode == .recording, let warning = model.recordingStorage.shortWarning {
                Text(warning).foregroundStyle(ScreenroomStyle.lamp).help(model.recordingStorage.warning ?? "")
            } else if model.mode == .recording, model.source == .display {
                Text("Starts right away on the display under your pointer.")
            } else {
                Text(model.source.detail)
            }
        }
    }

    @ViewBuilder private var sound: some View {
        ScreenroomStyle.hairline.frame(width: 1, height: 20).padding(.horizontal, 6)
        Button { model.systemAudio.toggle() } label: { Image(systemName: model.systemAudio ? "speaker.wave.2.fill" : "speaker.slash") }
            .buttonStyle(QuietButtonStyle(isOn: model.systemAudio))
            .help(model.systemAudio ? "System audio is on" : "System audio is off")
            .accessibilityLabel("Include system audio in recording")
            .accessibilityAddTraits(model.systemAudio ? .isSelected : [])
        Button { model.microphone.toggle() } label: { Image(systemName: model.microphone ? "mic.fill" : "mic.slash") }
            .buttonStyle(QuietButtonStyle(isOn: model.microphone))
            .help(model.microphone ? "Microphone is on" : "Microphone is off")
            .accessibilityLabel("Include microphone in recording")
            .accessibilityAddTraits(model.microphone ? .isSelected : [])
        if model.microphone {
            Menu { MicrophonePicker(model: model).pickerStyle(.inline) } label: { Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)) }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(QuietButtonStyle(minWidth: 22))
                .help("Choose a microphone").accessibilityLabel("Choose a microphone")
        }
    }

    @ViewBuilder private var running: some View {
        Circle().fill(ScreenroomStyle.recording).frame(width: 12, height: 12).padding(.trailing, 12).accessibilityHidden(true)
        Text(model.isRecording ? "Recording" : "Saving…").font(ScreenroomStyle.display(30))
        if let start = model.capture.startedAt {
            Text(start, style: .timer).font(ScreenroomStyle.display(30)).monospacedDigit()
                .foregroundStyle(ScreenroomStyle.quietInk).padding(.leading, 12)
        }
        Spacer(minLength: 20)
        Button { model.capture.stopRecording() } label: { Label("Stop & save", systemImage: "stop.fill") }
            .buttonStyle(LampButtonStyle(tint: ScreenroomStyle.recording, height: 48))
            .disabled(!model.isRecording)
    }
}

extension View {
    /// The dark console that floats over the wall.
    func boothPanel() -> some View {
        foregroundStyle(ScreenroomStyle.ink)
            .padding(.leading, 24).padding(.trailing, 16)
            .frame(maxWidth: 900).frame(height: Booth.height)
            .background(ScreenroomStyle.booth, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(ScreenroomStyle.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }
}
