#if os(iOS)
import AVFoundation
import FoodLog
import StrandDesign
import SwiftUI
import VisionKit

/// Reads a barcode with the camera, or typed in, and looks it up.
struct FoodScanView: View {
    let found: (Food) -> Void
    /// Called with a barcode nobody knows, to enter the product by hand.
    let create: (Int64) -> Void

    private enum Phase: Equatable { case scanning, looking, missing(Int64), notAllowed(Int64), failed(Int64) }

    @AppStorage(FoodStore.onlineKey) private var online = false
    @State private var phase = Phase.scanning
    @State private var camera: Bool?
    @State private var typed = ""

    var body: some View {
        Form {
            if camera == true && phase == .scanning {
                BarcodeCamera { if let code = Barcode.parse($0) { look(code) } }
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
                    .accessibilityLabel(german("Kamera, halte den Barcode ins Bild"))
            }
            Section { content } .listRowBackground(StrandPalette.surfaceRaised)
        }
        .foodForm()
        .navigationTitle(german("Barcode"))
        .task {
            guard DataScannerViewController.isSupported else { camera = false; return }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            camera = allowed && DataScannerViewController.isAvailable
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .scanning:
            if camera == false { note("Die Kamera ist nicht verfügbar. Erlaube sie in den iPhone-Einstellungen unter NOOP, oder tippe die Zahl ein.") }
            HStack {
                TextField(text: $typed, prompt: german("Zahl unter dem Barcode")) { german("Zahl unter dem Barcode") }
                    .keyboardType(.numberPad).font(StrandFont.bodyNumber)
                Button { if let code = Barcode.parse(typed) { look(code) } } label: { german("Suchen") }
                    .buttonStyle(.borderless)
                    .disabled(Barcode.parse(typed) == nil)
            }
            .frame(minHeight: 44)
        case .looking: HStack { ProgressView(); note("Sucht das Produkt …") }
        case .missing(let code):
            note("Für dieses Produkt (\(code)) gibt es keine vollständigen Nährwerte. Erfasse es einmal selbst, danach findet es der Scanner.")
            button("Produkt erfassen") { create(code) }
            button("Anderen Barcode scannen") { phase = .scanning }
        case .notAllowed(let code):
            note("Dieses Produkt (\(code)) ist nicht auf deinem iPhone. \(FoodSettingsView.onlineNote)")
            button("Online-Suche einschalten") { online = true; look(code) }
            button("Selbst erfassen") { create(code) }
            button("Anderen Barcode scannen") { phase = .scanning }
        case .failed(let code):
            note("Dieses Produkt (\(code)) ist nicht auf deinem iPhone, und Open Food Facts ist gerade nicht erreichbar.")
            button("Nochmals versuchen") { look(code) }
            button("Selbst erfassen") { create(code) }
            button("Anderen Barcode scannen") { phase = .scanning }
        }
    }

    private func look(_ code: Int64) {
        guard phase != .looking else { return }
        phase = .looking
        Task {
            switch await FoodStore.shared.lookUp(barcode: code) {
            case .found(let food):
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                found(food)
            case .unknown: phase = .missing(code)
            case .notAllowed: phase = .notAllowed(code)
            case .failed: phase = .failed(code)
            }
        }
    }

    private func note(_ text: String) -> some View {
        german(text).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary).fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String, _ work: @escaping () -> Void) -> some View {
        Button(action: work) { german(title).font(StrandFont.body) }.foregroundStyle(StrandPalette.accent)
    }
}

private struct BarcodeCamera: UIViewControllerRepresentable {
    let read: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(read) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .itf14])],
                                                qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let read: (String) -> Void
        init(_ read: @escaping (String) -> Void) { self.read = read }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                if let text = code.payloadStringValue { read(text); return }
            }
        }
    }
}
#endif
