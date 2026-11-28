import SwiftUI
import VisionKit
import AVFoundation

struct CashierView: View {
    @EnvironmentObject var store: AppStore
    @State private var code = ""
    @State private var scanning = false
    @State private var selected: Order?
    @State private var resolving = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text("Caja y Cocina UCT").font(.title2.bold()).foregroundStyle(CasinoStyle.blue)
                Text("Escanea una comanda o abre un pedido de la cola para gestionar su retiro.").foregroundStyle(.secondary)
                VStack(alignment:.leading,spacing:14) {
                    Button {Task {await startScanner()}} label:{Label("Escanear QR",systemImage:"qrcode.viewfinder").frame(maxWidth:.infinity)}.casinoButton(prominent:true)
                    TextField("Pegar código de retiro",text:$code).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    Button("Abrir pedido") {Task {await resolve(code)}}.casinoButton().disabled(code.isEmpty || resolving)
                }.casinoCard()
                Text("Pedidos activos").font(.headline).foregroundStyle(CasinoStyle.blue)
                ForEach(store.orders.filter {$0.status != "delivered"}) {order in
                    VStack(alignment:.leading,spacing:12) {
                        OrderRow(order:order)
                        NavigationLink {OrderDetailView(initial:order)} label:{Label("Abrir comanda",systemImage:"receipt").frame(maxWidth:.infinity)}.casinoButton(prominent:true)
                    }.casinoCard()
                }
                if store.orders.allSatisfy({$0.status == "delivered"}) {Text("No hay pedidos pendientes.").foregroundStyle(.secondary)}
            }.padding(16)
        }.background(CasinoStyle.background).navigationTitle("Caja").navigationBarTitleDisplayMode(.inline).toolbar(.visible,for:.navigationBar).refreshable {await store.refresh()}
            .sheet(isPresented:$scanning,onDismiss:{if !code.isEmpty {Task {await resolve(code)}}}) {
                NavigationStack {
                    QRScanner(found:{value in code=value;scanning=false},failed:{message in scanning=false;store.error=message})
                        .ignoresSafeArea(edges:.bottom)
                        .navigationTitle("Escanear comanda")
                        .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cancelar") {scanning=false}}}
                }
            }
            .sheet(item:$selected) {order in
                NavigationStack {OrderDetailView(initial:order).toolbar {ToolbarItem(placement:.confirmationAction) {Button("Cerrar") {selected=nil}}}}
            }
    }
    private func resolve(_ value:String) async {
        resolving=true
        defer {resolving=false}
        do {let result:Order=try await store.api.request("/cashier/resolve-code",method:"POST",body:["code":value]); selected=result}
        catch {store.report(error)}
    }
    private func startScanner() async {
        guard DataScannerViewController.isSupported else {
            store.error="La cámara QR no está disponible en este dispositivo o simulador. Puedes pegar el código o abrir la comanda de la lista."
            return
        }
        let allowed=await AVCaptureDevice.requestAccess(for:.video)
        guard allowed && DataScannerViewController.isAvailable else {
            store.error="Permite el acceso a la cámara en Ajustes para escanear códigos QR."
            return
        }
        code=""
        scanning=true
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
            DispatchQueue.main.async {context.coordinator.failed("No se pudo iniciar la cámara. Abre la comanda desde la lista.")}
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
