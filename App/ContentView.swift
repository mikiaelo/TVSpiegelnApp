import SwiftUI
import ReplayKit

struct ContentView: View {
    @StateObject private var tvs = TVBrowser()
    @State private var picker = BroadcastPicker()
    @State private var isCaptured = UIScreen.main.isCaptured

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "tv.and.mediabox")
                        .font(.system(size: 64))
                        .foregroundStyle(.tint)
                        .padding(.top, 24)

                    Text("iPhone-Bildschirm mit Ton auf dem Fernseher")
                        .font(.headline)
                        .multilineTextAlignment(.center)

                    tvCard
                    broadcastCard
                    tipsView

                    BroadcastPickerHost(picker: picker).frame(width: 1, height: 1).opacity(0.01)
                }
                .padding()
            }
            .navigationTitle("TV Spiegeln")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { tvs.start() }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            isCaptured = UIScreen.main.isCaptured
        }
    }

    private var tvCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: tvs.tvNames.isEmpty ? "1.circle" : "checkmark.circle.fill")
                    .foregroundStyle(tvs.tvNames.isEmpty ? Color.secondary : Color.green)
                    .font(.title2)
                Text(tvs.tvNames.isEmpty ? "Fernseher wird gesucht…" : "Fernseher gefunden")
                    .font(.body.weight(.semibold))
                Spacer()
                if tvs.tvNames.isEmpty { ProgressView() }
            }
            if tvs.tvNames.isEmpty {
                Text("Öffne auf dem Fernseher die App **TV Spiegeln**. iPhone und Fernseher müssen im selben WLAN sein.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(tvs.tvNames, id: \.self) { name in
                    Label(name, systemImage: "tv").font(.subheadline)
                }
                if tvs.tvNames.count > 1 {
                    Text("Es wird mit dem ersten gefundenen Fernseher verbunden. Schließe die App auf den anderen Fernsehern.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if tvs.permissionProblem {
                Label("Bitte erlaube den Zugriff auf das lokale Netzwerk: Einstellungen → Datenschutz & Sicherheit → Lokales Netzwerk → TV Spiegeln.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
                Button("Erneut suchen") { tvs.restart() }.font(.footnote)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var broadcastCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: isCaptured ? "checkmark.circle.fill" : "2.circle")
                    .foregroundStyle(isCaptured ? Color.green : Color.secondary)
                    .font(.title2)
                Text(isCaptured ? "Übertragung läuft" : "Übertragung starten")
                    .font(.body.weight(.semibold))
                Spacer()
            }
            Button { picker.show() } label: {
                Label(isCaptured ? "Übertragung beenden…" : "Übertragung starten",
                      systemImage: "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(tvs.tvNames.isEmpty && !isCaptured)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var tipsView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Der Ton kommt vom Fernseher. Spielt das iPhone ihn zusätzlich ab, stell das iPhone leise.",
                  systemImage: "speaker.wave.2")
            Label("Starten geht auch über die Kontrollzentrale: Bildschirmaufnahme lange drücken → „TV Spiegeln“.",
                  systemImage: "switch.2")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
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
