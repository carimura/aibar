import AppKit
import SwiftUI

@MainActor
final class Meter: ObservableObject {
    @Published var readings: [Provider: Usage] = [:]
    @Published var loading: Set<Provider> = []
    @Published var failed: Set<Provider> = []
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc func refresh() {
        for provider in Provider.allCases where loading.insert(provider).inserted {
            Task {
                let reading = await Task.detached(priority: .utility) { fetch(provider) }.value
                if let reading, !reading.rows.isEmpty || reading.fable != nil {
                    readings[provider] = reading
                    failed.remove(provider)
                } else {
                    readings.removeValue(forKey: provider)
                    failed.insert(provider)
                }
                loading.remove(provider)
            }
        }
    }

    func percentage(for provider: Provider) -> String {
        readings[provider]?.rows.map { $0.1.remaining }.min().map { "\($0)%" } ?? "–"
    }

    var menuBarImage: NSImage {
        let content = HStack(spacing: 7) {
            ForEach(Provider.allCases, id: \.self) { provider in
                HStack(spacing: 2) {
                    if let url = Bundle.main.url(forResource: "ProviderIcon-" + provider.rawValue, withExtension: "svg"),
                       let logo = NSImage(contentsOf: url) {
                        Image(nsImage: logo).resizable().frame(width: 20, height: 20)
                    } else {
                        Text(provider == .codex ? "OA" : provider == .claude ? "Cl" : "Gm")
                    }
                    Text(verbatim: self.percentage(for: provider))
                }
            }
        }.font(.system(size: 12).monospacedDigit()).foregroundStyle(.black).fixedSize()
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = true
        return image
    }
}

struct Popup: View {
    @ObservedObject var meter: Meter

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Provider.allCases, id: \.self) { provider in
                VStack(alignment: .leading, spacing: 9) {
                    Text(provider.name).font(.system(size: 20, weight: .semibold))
                    if let usage = meter.readings[provider] {
                        let fableRow = provider == .claude ? usage.fable.map { [("Fable weekly", $0)] } : nil
                        ForEach(Array((usage.rows + (fableRow ?? [])).enumerated()), id: \.offset) { row in
                            let (label, quota) = row.element
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(label)
                                    Spacer()
                                    Text("\(quota.remaining)% left").monospacedDigit()
                                }
                                ProgressView(value: Double(quota.remaining), total: 100)
                                    .accessibilityLabel("\(label) remaining")
                            }
                        }
                        if provider == .claude && usage.fable == nil {
                            Text("Fable weekly · Unavailable").foregroundStyle(.secondary)
                        }
                        if let reset = usage.resetFooter(for: provider) {
                            Text(reset).font(.system(size: 15)).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(meter.failed.contains(provider) ? "Usage unavailable" : "Checking usage…")
                            .foregroundStyle(.secondary)
                    }
                }
                Divider()
            }
            HStack {
                Button("Refresh") { meter.refresh() }
                    .disabled(!meter.loading.isEmpty)
                Spacer()
                Button("Quit AIBar") { NSApplication.shared.terminate(nil) }
            }.controlSize(.large)
        }.font(.system(size: 17)).padding(16).frame(width: 320)
    }
}

@main
struct AIBar: App {
    @StateObject private var meter = Meter()

    var body: some Scene {
        MenuBarExtra {
            Popup(meter: meter)
        } label: {
            Image(nsImage: meter.menuBarImage).accessibilityLabel("OpenAI \(meter.percentage(for: .codex)), Anthropic \(meter.percentage(for: .claude)), Google \(meter.percentage(for: .gemini)) remaining")
        }.menuBarExtraStyle(.window)
    }
}
