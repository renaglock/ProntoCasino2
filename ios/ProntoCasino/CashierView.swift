import SwiftUI
import VisionKit
import AVFoundation

struct CashierView: View {
    @EnvironmentObject var store: AppStore
    @State private var code = ""
    @State private var scanning = false
    @State private var selected: Order?
    @State private var resolving = false
    @State private var filter="active"
    @State private var selectedVerification:PickupVerification?
    private var shown:[Order] {store.orders.filter {filter=="active" ? $0.isActive : !$0.isActive}}
    @Environment(\.horizontalSizeClass) private var widthClass

    var body: some View {
        GeometryReader { geometry in
            let wide = widthClass == .regular && geometry.size.width >= 830 && geometry.size.width > geometry.size.height
            HStack(spacing: 0) {
                queue(wide: wide)
                    .frame(width: wide ? min(440, geometry.size.width * 0.40) : nil)
                if wide {
                    Divider()
                    if let selected {
                        detail(selected)
                    } else {
                        ContentUnavailableView("Selecciona una comanda", systemImage: "receipt",
                                               description: Text("Elige un pedido de la cola o escanea su QR."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .sheet(item: Binding(get: { wide ? nil : selected }, set: { if !wide { selected = $0 } })) { order in
                NavigationStack {
                    detail(order).toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { selected = nil } }
                    }
                }
            }
        }
        .background(CasinoStyle.background)
        .navigationTitle("Caja").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $scanning, onDismiss: {
            if !code.isEmpty { Task { await resolve(code) } }
        }) {
            PickupScannerSheet { value in code = value; scanning = false }
        }
    }

    private func detail(_ order: Order) -> some View {
        OrderDetailView(initial: order, scannedVerification: selectedVerification)
            .id(selectedVerification?.verificationToken ?? order.id)
            .frame(maxWidth: .infinity)
    }

    private func queue(wide: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("Caja y Cocina UCT").font(.title2.bold()).foregroundStyle(CasinoStyle.blue)
                Button {
                    code = ""
                    scanning = true
                } label: {
                    Label("Escanear QR", systemImage: "qrcode.viewfinder")
                        .font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 52)
                }.casinoButton(prominent: true).disabled(resolving)
                if resolving { ProgressView("Validando QR…") }
                OrderSoundSettings()
                HStack {
                    queueFilter("Activos", value: "active", icon: "tray.full.fill")
                    queueFilter("Historial", value: "history", icon: "clock.fill")
                }
                ForEach(shown) { order in
                    VStack(alignment: .leading, spacing: 12) {
                        OrderRow(order: order)
                        Button {
                            selectedVerification = nil
                            selected = order
                        } label: {
                            Label("Abrir comanda", systemImage: "receipt")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                        }.casinoButton(prominent: true)
                    }.casinoCard().overlay {
                        if wide && selected?.id == order.id {
                            RoundedRectangle(cornerRadius: 20).strokeBorder(CasinoStyle.blue, lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
                }
                if shown.isEmpty { Text("No hay pedidos en esta sección.").foregroundStyle(.secondary) }
            }.padding(16)
        }.refreshable { await store.refresh() }
    }

    private func queueFilter(_ title: String, value: String, icon: String) -> some View {
        Button {
            if filter != value { selected = nil; selectedVerification = nil; filter = value }
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, minHeight: 44)
        }
        .casinoButton(prominent: filter == value)
        .accessibilityAddTraits(filter == value ? .isSelected : [])
    }

    private func resolve(_ value:String) async {
        resolving=true;code="";selectedVerification=nil
        defer {resolving=false}
        do {
            selectedVerification=nil
            let result:Order=try await store.api.request("/cashier/resolve-code",method:"POST",body:["code":value])
            if result.status=="ready" {
                let verified:PickupVerification=try await store.api.request("/cashier/pickup-verifications",method:"POST",body:["code":value,"order_id":result.id])
                selectedVerification=verified
                store.remember(verified.order)
                selected=verified.order
            } else {store.remember(result);selected=result}
        } catch {store.report(error)}
    }
}

struct PickupScannerSheet:View {
    @Environment(\.dismiss) private var dismiss
    let found:(String)->Void
    @State private var ready=false
    @State private var message:String?
    var body:some View {
        NavigationStack {
            Group {
                if let message {
                    ContentUnavailableView("Cámara requerida",systemImage:"camera",description:Text(message))
                } else if ready {
                    QRScanner(found:found,failed:{message=$0}).ignoresSafeArea(edges:.bottom)
                } else {ProgressView("Preparando cámara…")}
            }.navigationTitle("Escanear comanda").navigationBarTitleDisplayMode(.inline)
                .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cancelar") {dismiss()}}}
                .task {
                    guard DataScannerViewController.isSupported else {message="Usa un iPhone o iPad compatible con cámara para escanear el QR. No se puede confirmar una entrega sin escanear.";return}
                    let allowed=await AVCaptureDevice.requestAccess(for:.video)
                    guard allowed && DataScannerViewController.isAvailable else {message="Activa el permiso de Cámara en Ajustes para Pronto Casino y vuelve a abrir el escáner.";return}
                    ready=true
                }
        }
    }
}

// UIKit bridge is limited to Apple's native camera scanner.
struct QRScanner: UIViewControllerRepresentable {
    let found: (String)->Void
    let failed: (String)->Void
    func makeCoordinator() -> Coordinator {Coordinator(found:found,failed:failed)}
    func makeUIViewController(context:Context) -> DataScannerViewController {
        let controller=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],qualityLevel:.balanced,recognizesMultipleItems:false,isGuidanceEnabled:true,isHighlightingEnabled:true)
        controller.delegate=context.coordinator
        do {try controller.startScanning()} catch {
            DispatchQueue.main.async {context.coordinator.failed("No se pudo iniciar la cámara. Cierra el escáner y vuelve a intentarlo. La entrega requiere escanear el QR.")}
        }
        return controller
    }
    func updateUIViewController(_ controller:DataScannerViewController,context:Context) {}
    static func dismantleUIViewController(_ controller:DataScannerViewController,coordinator:Coordinator) {controller.stopScanning()}
    class Coordinator: NSObject,DataScannerViewControllerDelegate {
        let found: (String)->Void
        var completed=false
        let failed: (String)->Void
        init(found:@escaping (String)->Void,failed:@escaping (String)->Void) {self.found=found;self.failed=failed}
        func dataScanner(_ dataScanner:DataScannerViewController,didAdd addedItems:[RecognizedItem],allItems:[RecognizedItem]) {
            guard !completed else {return}
            for item in addedItems {
                if case .barcode(let barcode)=item,let value=barcode.payloadStringValue {
                    completed=true
                    dataScanner.stopScanning()
                    found(value)
                    return
                }
            }
        }
    }
}
