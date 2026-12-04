import SwiftUI
import CoreImage.CIFilterBuiltins

struct OrdersView: View {
    @EnvironmentObject var store:AppStore
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                ReadyOrdersNotice()
                OrderSoundSettings()
                Text("Mis Reservas y Comandas UCT").font(.title2.bold()).foregroundStyle(CasinoStyle.blue)
                HStack {Text("Revisa el estado de tus reservas y el detalle para retiro en casino.").font(.subheadline).foregroundStyle(.secondary);Spacer();Button {Task {await store.refresh()}} label:{Label("Refrescar",systemImage:"arrow.clockwise")}.casinoButton()}
                if store.orders.isEmpty {ContentUnavailableView("Aún no hay reservas",systemImage:"receipt",description:Text("Tus comandas aparecerán aquí."))}
                LazyVStack(spacing:14) {
                    ForEach(store.orders) {order in
                        VStack(alignment:.leading,spacing:12) {
                            OrderRow(order:order)
                            HStack {Spacer();NavigationLink {OrderDetailView(initial:order)} label:{Label("Ver QR y Detalle",systemImage:"qrcode")}.casinoButton(prominent:true)}
                        }.casinoCard()
                    }
                }
            }.padding(16)
        }.background(CasinoStyle.background).toolbar(.hidden,for:.navigationBar).refreshable {await store.refresh()}
    }
}
struct OrderRow:View {
    let order:Order
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.top) {Text("Comanda #\(order.displayCode)").font(.headline).foregroundStyle(CasinoStyle.blue);Spacer();Text(order.statusLabel).font(.caption.bold()).foregroundStyle(order.status=="cancelled" ? .red : (order.status=="pending" ? .orange : CasinoStyle.green))}
            Text("Platos: \(order.items.map {"\($0.quantity)x \($0.name)"}.joined(separator:", "))").font(.subheadline).foregroundStyle(.secondary)
            if !order.customerNote.isEmpty {OrderNoteView(text:order.customerNote)}
            Text("Total: \(money(order.total))").font(.headline)
            Text("\(order.customerName) · \(order.day)").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct OrderDetailView: View {
    @EnvironmentObject var store:AppStore
    let initial:Order
    var scannedVerification:PickupVerification? = nil
    @State private var code:String?
    @State private var verification:PickupVerification?
    @State private var scanning=false
    @State private var scannedCode:String?
    @State private var verifying=false
    @State private var confirmDelivery=false
    @State private var cancelling=false
    var order:Order {store.orders.first {$0.id==initial.id} ?? initial}
    var body:some View {
        List {
            Section {
                Text("#\(order.displayCode)").font(.largeTitle.bold())
                Label(order.statusLabel,systemImage:order.status=="cancelled" ? "xmark.circle.fill" : (order.status=="delivered" ? "checkmark.circle.fill" : "clock"))
                    .foregroundStyle(order.status=="cancelled" ? .red : CasinoStyle.blue)
                Text(order.customerName).foregroundStyle(.secondary)
                Text(order.day).font(.caption)
            }
            if !order.customerNote.isEmpty {Section {OrderNoteView(text:order.customerNote)}}
            if order.status=="ready" && store.user?.id==order.userId {
                Section {Label("¡Tu pedido está listo! Acércate a caja y muestra tu QR.",systemImage:"checkmark.seal.fill").font(.headline).foregroundStyle(CasinoStyle.blue)}
            }
            if store.user?.id==order.userId && order.isActive {
                Section("Código de retiro") {
                    if let code {
                        if let image=qr(code) {
                            Image(uiImage:image).interpolation(.none).resizable().scaledToFit()
                                .padding(20).background(.white).frame(maxWidth:300).frame(maxWidth:.infinity)
                                .accessibilityLabel("Código QR de retiro de la comanda \(order.displayCode)")
                        }
                        Text("Muestra este QR al cajero. Debe escanearlo para confirmar tu retiro.").font(.footnote)
                    } else {ProgressView("Cargando código…")}
                }
            }
            Section("Detalle") {
                ForEach(order.items) {item in
                    LabeledContent("\(item.quantity) × \(item.name)",value:money(item.quantity*item.unitPrice))
                }
                LabeledContent("Total",value:money(order.total)).font(.headline)
                LabeledContent("Medio de pago",value:order.payment.sourceLabel)
                Text("Pago simulado — sin cobro real").font(.footnote).foregroundStyle(.secondary)
            }
            if let cancellation=order.cancellation {
                Section("Pedido anulado") {
                    LabeledContent("Devolución simulada",value:money(cancellation.refundAmount)).font(.headline)
                    Text(cancellation.reason)
                    Text("Registrada por \(cancellation.actorName)").font(.caption).foregroundStyle(.secondary)
                    Text(cancellation.createdAt).font(.caption).foregroundStyle(.secondary)
                    Text(order.payment.source=="legacy" ? "Pedido anterior a la billetera: anulación registrada sin abonar saldo." : "Importe devuelto a \(order.payment.sourceLabel). No se devuelve dinero real.").font(.footnote)
                }
            }
            if store.user?.isStaff==true {
                if order.isActive {
                    Section("Caja y cocina") {
                        if order.status=="pending" {Button {Task {await store.status(order,to:"confirmed")}} label:{Label("Confirmar preparación",systemImage:"flame.fill").font(.headline).frame(maxWidth:.infinity,minHeight:48)}.casinoButton(prominent:true)}
                        if order.status=="confirmed" {Button {Task {await store.status(order,to:"ready")}} label:{Label("Marcar listo para retirar",systemImage:"checkmark.circle.fill").font(.headline).frame(maxWidth:.infinity,minHeight:48)}.casinoButton(prominent:true)}
                        if order.status=="ready" {
                            Button {scannedCode=nil;scanning=true} label:{Label("Escanear QR para entregar",systemImage:"qrcode.viewfinder").font(.headline).frame(maxWidth:.infinity,minHeight:48)}
                                .casinoButton(prominent:true).accessibilityIdentifier("order.scan")
                            if verifying {ProgressView("Validando QR…")}
                            TimelineView(.periodic(from:.now,by:1)) {context in
                                let valid=verification.map {$0.expiresAt > context.date.timeIntervalSince1970 && $0.order.id==order.id} ?? false
                                VStack(alignment:.leading,spacing:12) {
                                    Text(valid ? "QR verificado. Confirma el retiro de esta comanda." : "Es obligatorio escanear el QR del estudiante antes de entregar.").font(.footnote).foregroundStyle(.secondary)
                                    Button {confirmDelivery=true} label:{Label("Confirmar entrega",systemImage:"bag.fill").font(.headline).frame(maxWidth:.infinity,minHeight:48)}.casinoButton(prominent:true)
                                        .disabled(!valid).accessibilityIdentifier("order.deliver")
                                }
                            }
                        }
                    }.disabled(store.busy || verifying)
                }
                if order.canCancel {
                    Section {
                        Button(role:.destructive) {cancelling=true} label:{Label("Anular pedido / devolución",systemImage:"arrow.uturn.backward.circle")}
                            .accessibilityIdentifier("order.cancel")
                    } footer:{Text("Registra el motivo y una devolución simulada. La comanda se conserva en el historial.")}
                    .disabled(store.busy || verifying)
                }
            }
        }.scrollContentBackground(.hidden).background(CasinoStyle.background)
            .navigationTitle("Comanda").navigationBarTitleDisplayMode(.inline).toolbar(.visible,for:.navigationBar)
            .refreshable {await refreshDetail()}
            .onAppear {if let scannedVerification,scannedVerification.order.id==order.id,scannedVerification.isValid {verification=scannedVerification}}
            .task {await refreshDetail()}
            .task(id:order.status) {
                if order.status != "ready" {verification=nil}
                guard store.user?.id==order.userId && order.isActive else {code=nil;return}
                do {let result:PickupCode=try await store.api.request("/orders/\(order.id)/pickup-code");code=result.code}
                catch {store.report(error)}
            }
            .sheet(isPresented:$scanning,onDismiss:{if let scannedCode {Task {await verify(scannedCode)}}}) {
                PickupScannerSheet {value in scannedCode=value;scanning=false}
            }
            .sheet(isPresented:$cancelling) {CancelOrderView(order:order)}
            .confirmationDialog("¿Confirmar retiro de la comanda #\(order.displayCode)?",isPresented:$confirmDelivery,titleVisibility:.visible) {
                Button("Entregar pedido") {
                    guard let verification else {return}
                    Task {if await store.deliver(order,verification:verification) != nil {self.verification=nil}}
                }
            } message:{Text("El QR se utilizará una sola vez y el pedido pasará a Entregado.")}
    }
    private func refreshDetail() async {
        do {let fresh:Order=try await store.api.request("/orders/\(initial.id)");store.remember(fresh)}
        catch {store.report(error)}
    }
    private func verify(_ value:String) async {
        scannedCode=nil;verification=nil;verifying=true
        defer {verifying=false}
        do {
            let result:PickupVerification=try await store.api.request("/cashier/pickup-verifications",method:"POST",body:["code":value,"order_id":order.id])
            verification=result;store.remember(result.order)
        } catch {store.report(error)}
    }
    private func qr(_ value: String) -> UIImage? {
        let filter=CIFilter.qrCodeGenerator()
        filter.message=Data(value.utf8)
        filter.correctionLevel="M"
        guard let output=filter.outputImage?.transformed(by:CGAffineTransform(scaleX:8,y:8)),
              let image=CIContext().createCGImage(output,from:output.extent) else {return nil}
        return UIImage(cgImage:image)
    }
}


struct CancelOrderView:View {
    @EnvironmentObject var store:AppStore
    @Environment(\.dismiss) private var dismiss
    let order:Order
    @State private var reason=""
    @State private var key=UUID().uuidString
    @State private var confirming=false
    private var trimmed:String {reason.trimmingCharacters(in:.whitespacesAndNewlines)}
    var body:some View {
        NavigationStack {
            Form {
                Section("Comanda #\(order.displayCode)") {
                    LabeledContent("Devolución simulada",value:money(order.total))
                    Text(order.payment.source=="legacy" ? "Pedido anterior a la billetera: se registra la anulación, sin abonar saldo." : "Se devolverá el importe completo a \(order.payment.sourceLabel), incluso si la tarjeta fue eliminada. No se devuelve dinero real.").font(.footnote)
                }
                Section("Motivo obligatorio") {
                    TextField("Ej.: devolución solicitada por el cliente",text:$reason,axis:.vertical).lineLimit(3...6)
                        .accessibilityIdentifier("cancel.reason")
                    Text("\(reason.count)/500 caracteres").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button("Confirmar anulación",role:.destructive) {confirming=true}
                        .disabled(trimmed.count<3 || trimmed.count>500 || store.busy).accessibilityIdentifier("cancel.confirm")
                } footer:{Text("Se guardará el motivo y tu usuario. Los platos preparados o devueltos no se repondrán automáticamente al stock.")}
            }.disabled(store.busy).navigationTitle("Anular pedido").navigationBarTitleDisplayMode(.inline)
                .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cerrar") {dismiss()}.disabled(store.busy)}}
                .interactiveDismissDisabled(store.busy)
                .onChange(of:reason) {_,_ in key=UUID().uuidString}
                .confirmationDialog("¿Anular la comanda #\(order.displayCode)?",isPresented:$confirming,titleVisibility:.visible) {
                    Button("Anular y registrar devolución",role:.destructive) {
                        Task {if await store.cancel(order,reason:trimmed,key:key) != nil {dismiss()}}
                    }
                } message:{Text("Esta acción no se puede deshacer. Devolución simulada: \(money(order.total)).")}
        }
    }
}
