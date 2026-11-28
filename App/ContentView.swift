import SwiftUI
import ReplayKit

struct ContentView: View {
    @StateObject private var cast = CastManager()
    @State private var picker = BroadcastPicker()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "tv.and.mediabox")
                        .font(.system(size: 64))
                        .foregroundStyle(.tint)
                        .padding(.top, 24)

                    Text("iPhone-Bildschirm auf dem Philips OLED anzeigen")
                        .font(.headline)
                        .multilineTextAlignment(.center)

                    StepCard(number: 1,
                             title: cast.deviceName.map { "Verbunden mit \($0)" } ?? "Fernseher wählen",
                             done: cast.isConnected,
                             buttonTitle: cast.isConnected ? "Anderen TV wählen" : "TV suchen",
                             systemImage: "tv") {
                        cast.chooseTV()
                    }

                    StepCard(number: 2,
                             title: cast.streamReady ? "Bildschirmübertragung läuft" : "Bildschirmübertragung starten",
                             done: cast.streamReady,
                             buttonTitle: cast.streamReady ? "Übertragung beenden…" : "Übertragung starten",
                             systemImage: "record.circle") {
                        picker.show()
                    }

                    statusView

                    if cast.isCasting {
                        Button(role: .destructive) { cast.stopCasting() } label: {
                            Label("Wiedergabe auf dem TV stoppen", systemImage: "stop.fill")
                        }
                    } else if cast.isConnected && cast.streamReady {
                        Button { cast.startCasting() } label: {
                            Label("Erneut an TV senden", systemImage: "arrow.clockwise")
                        }
                    }

                    // Systemeigener Auswahl-Knopf (unsichtbar, wird per Button ausgelöst)
                    BroadcastPickerHost(picker: picker).frame(width: 1, height: 1).opacity(0.01)
                }
                .padding()
            }
            .navigationTitle("TV Spiegeln")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private var statusView: some View {
        if let error = cast.errorText {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).font(.footnote)
        } else if cast.isCasting {
            Label("Wird auf dem TV angezeigt (ca. 2–4 s Verzögerung). Du kannst die App jetzt verlassen.",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).font(.footnote)
        } else {
            Text("Tipp: iPhone und Fernseher müssen im selben WLAN sein.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct StepCard: View {
    let number: Int
    let title: String
    let done: Bool
    let buttonTitle: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                    .foregroundStyle(done ? .green : .secondary)
                    .font(.title2)
                Text(title).font(.body.weight(.semibold))
                Spacer()
            }
            Button(action: action) {
                Label(buttonTitle, systemImage: systemImage).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Hält den System-Picker für die Bildschirmaufnahme und kann ihn öffnen.
final class BroadcastPicker {
    let view: RPSystemBroadcastPickerView = {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        v.preferredExtension = (Bundle.main.bundleIdentifier ?? "") + ".broadcast"
        v.showsMicrophoneButton = false
        return v
    }()

    func show() {
        for case let button as UIButton in view.subviews {
            button.sendActions(for: .allTouchEvents)
        }
    }
}

struct BroadcastPickerHost: UIViewRepresentable {
    let picker: BroadcastPicker
    func makeUIView(context: Context) -> UIView { picker.view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
