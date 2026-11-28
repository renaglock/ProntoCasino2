import SwiftUI
import CoreImage.CIFilterBuiltins

struct OrdersView: View {
    @EnvironmentObject var store:AppStore
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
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
            HStack(alignment:.top) {Text("Comanda #\(order.comanda)").font(.headline).foregroundStyle(CasinoStyle.blue);Spacer();Text(order.statusLabel).font(.caption.bold()).foregroundStyle(order.status=="pending" ? .orange : CasinoStyle.green)}
            Text("Platos: \(order.items.map {"\($0.quantity)x \($0.name)"}.joined(separator:", "))").font(.subheadline).foregroundStyle(.secondary)
            Text("Total: \(money(order.total))").font(.headline)
            Text("\(order.customerName) · \(order.day)").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct OrderDetailView: View {
    @EnvironmentObject var store: AppStore
    let initial: Order
    @State private var code: String?
    @State private var confirmDelivery = false
    var order: Order {store.orders.first {$0.id == initial.id} ?? initial}
    var body: some View {
        List {
            Section {
                Text("#\(order.comanda)").font(.largeTitle.bold())
                Label(order.statusLabel,systemImage:order.status == "delivered" ? "checkmark.circle.fill" : "clock")
                Text(order.customerName).foregroundStyle(.secondary)
                Text(order.day).font(.caption)
            }
            if store.user?.id == order.userId && order.status != "delivered" {
                Section("Código de retiro") {
                    if let code {
                        if let image=qr(code) {
                            Image(uiImage:image).interpolation(.none).resizable().scaledToFit()
                                .padding(20).background(.white).frame(maxWidth:300).frame(maxWidth:.infinity)
                                .accessibilityLabel("Código QR de retiro de la comanda \(order.comanda)")
                        }
                        Text("Muestra este código en caja. Es de un solo uso.").font(.footnote)
                        ShareLink(item:code) {Label("Compartir código de prueba",systemImage:"square.and.arrow.up")}
                    } else {ProgressView("Cargando código…")}
                }
            }
            Section("Detalle") {
                ForEach(order.items) {item in
                    LabeledContent("\(item.quantity) × \(item.name)",value:money(item.quantity*item.unitPrice))
                }
                LabeledContent("Total",value:money(order.total)).font(.headline)
                Text("Pago simulado — sin cobro real").font(.footnote).foregroundStyle(.secondary)
            }
            if store.user?.isStaff == true && order.status != "delivered" {
                Section("Caja y cocina") {
                    if order.status == "pending" {Button("Confirmar preparación") {Task {await store.status(order,to:"confirmed")}}}
                    if order.status == "confirmed" {Button("Marcar listo para retirar") {Task {await store.status(order,to:"ready")}}}
                    if order.status == "ready" {Button("Confirmar entrega") {confirmDelivery=true}.accessibilityIdentifier("order.deliver")}
                }.disabled(store.busy)
            }
        }.navigationTitle("Comanda").navigationBarTitleDisplayMode(.inline).toolbar(.visible,for:.navigationBar)
            .refreshable {await store.refresh()}
            .task(id:order.status) {
                guard store.user?.id == order.userId && order.status != "delivered" else {code=nil;return}
                do {let result:PickupCode=try await store.api.request("/orders/\(order.id)/pickup-code");code=result.code}
                catch {store.report(error)}
            }
            .confirmationDialog("¿Entregar la comanda #\(order.comanda)?",isPresented:$confirmDelivery,titleVisibility:.visible) {
                Button("Entregar pedido") {Task {await store.deliver(order)}}
            } message: {Text("El código de retiro quedará utilizado.")}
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
