import Foundation

struct User: Codable, Identifiable {
    let id: String
    let name: String
    let email: String
    let role: String
    var isStaff: Bool { role == "cashier" || role == "admin" }
    var roleLabel: String { ["client":"Estudiante", "cashier":"Cajero", "admin":"Administrador"][role] ?? "Invitado" }
}

struct Product: Codable, Identifiable {
    let id: String
    let name: String
    let description: String
    let ingredients: String
    let category: String
    let price: Int
    let stock: Int
    let imageUrl: String?
    let unitCost: Int?
    let offerPrice: Int?
    let offerLabel: String?
    var sellingPrice: Int {offerPrice ?? price}
    var isOffer: Bool {offerPrice != nil}
    let active: Bool
}

struct OrderItem: Codable, Identifiable {
    let productId: String
    let name: String
    let quantity: Int
    let unitPrice: Int
    var id: String { productId }
}

struct Payment: Codable {
    let method: String
    let source:String
    let cardId:String?
    let sourceLabel:String
    let isSimulated: Bool
    let amount: Int
}

struct OrderCancellation: Codable {
    let reason:String
    let previousStatus:String
    let refundAmount:Int
    let createdAt:String
    let actorName:String
    let isSimulated:Bool
}
struct PickupVerification: Decodable {
    let order:Order
    let verificationToken:String
    let expiresAt:Double
    var isValid:Bool {Date().timeIntervalSince1970 < expiresAt}
}

struct Order: Codable, Identifiable {
    let id: String
    let userId: String
    let customerName: String
    let comanda: Int
    let orderCode: String?
    var displayCode: String { orderCode ?? String(comanda) }
    let day: String
    let total: Int
    let status: String
    let createdAt: String
    let items: [OrderItem]
    let payment: Payment
    let note:String?
    var customerNote:String {note?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""}
    let cancellation:OrderCancellation?
    var isActive:Bool {["pending","confirmed","ready"].contains(status)}
    var canCancel:Bool {status == "ready" || status == "delivered"}
    var statusLabel: String {
        ["pending":"Pendiente", "confirmed":"En preparación", "ready":"Listo para retirar", "delivered":"Entregado", "cancelled":"Anulado"][status] ?? status
    }
}

struct Credentials: Codable {
    let accessToken: String
    let refreshToken: String
}
struct LoginResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let user: User
}
struct APIMessage: Decodable { let ok: Bool }
struct PickupCode: Decodable { let code: String }
struct ProductID: Decodable { let id: String }
struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

func money(_ value: Int) -> String {
    value.formatted(.currency(code: "CLP").precision(.fractionLength(0)).locale(Locale(identifier: "es_CL")))
}

import SwiftUI

enum CasinoStyle {
    static let navy=Color(red:0.04,green:0.22,blue:0.44)
    static let green=Color(red:0.12,green:0.75,blue:0.40)
    static let blue=Color("InstitutionalBlue")
    static let background=Color(uiColor:UIColor {traits in traits.userInterfaceStyle == .dark ? UIColor.secondarySystemBackground : UIColor(red:0.95,green:0.95,blue:0.96,alpha:1)})
    static func category(_ name:String)->Color {
        if name.contains("Ejecutivo") {return .cyan}
        if name.contains("Hipocalórico") || name.contains("Vegetariano") {return .green}
        if name.contains("Rápidas") {return .orange}
        if name == "Bebidas" {return .teal}
        return blue
    }
    static func short(_ name:String)->String {
        name.replacingOccurrences(of:"Menú ",with:"").replacingOccurrences(of:"Comidas Rápidas",with:"Rápidas")
    }
}
extension View {
    func casinoCard(offer:Bool=false)->some View {
        self.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(offer ? CasinoStyle.green.opacity(0.08) : Color(.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:22))
            .overlay(RoundedRectangle(cornerRadius:22).stroke(Color.secondary.opacity(0.35),lineWidth:0.6))
    }
    @ViewBuilder func casinoButton(prominent:Bool=false,color:Color=CasinoStyle.blue)->some View {
        if #available(iOS 26.0,*) {
            if prominent {self.foregroundStyle(.white).buttonStyle(.glassProminent).tint(color)}
            else {self.buttonStyle(.glass).tint(color)}
        } else {
            if prominent {self.foregroundStyle(.white).buttonStyle(.borderedProminent).tint(color).buttonBorderShape(.capsule)}
            else {self.buttonStyle(.bordered).tint(color).buttonBorderShape(.capsule)}
        }
    }
    @ViewBuilder func casinoGlass()->some View {
        if #available(iOS 26.0,*) {self.glassEffect(.regular,in:.rect(cornerRadius:24))}
        else {self.background(.regularMaterial,in:RoundedRectangle(cornerRadius:24))}
    }
}

struct CasinoHeader:View {
    @EnvironmentObject var store:AppStore
    @State private var leaving=false
    @State private var configuringServer=false
    var body:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:12) {brand;Spacer(minLength:8);identity;serverButton;exitButton}
            HStack {brand;Spacer();serverButton;exitButton}
        }.padding(.horizontal,16).padding(.vertical,10)
            .background(CasinoStyle.navy).foregroundStyle(.white)
            .sheet(isPresented:$configuringServer) {ServerSettingsView()}
            .confirmationDialog("¿Cerrar sesión?",isPresented:$leaving,titleVisibility:.visible) {
                Button("Salir",role:.destructive) {Task {await store.logout()}}
            }
    }
    private var brand:some View {HStack(spacing:8) {Image("ProntoLogo").resizable().scaledToFit().frame(width:38,height:38).clipShape(RoundedRectangle(cornerRadius:9)).accessibilityHidden(true);Text("PRONTO\nCASINO UCT").font(.headline.bold()).fixedSize(horizontal:false,vertical:true)}}
    private var identity:some View {Text(store.user?.role == "admin" ? "Administrador" : (store.user?.name.components(separatedBy:" ").first ?? "")).font(.subheadline.bold())}
    private var serverButton:some View {Button {configuringServer=true} label:{Image(systemName:"network")}.casinoButton(color:.white).accessibilityLabel("Configurar servidor").disabled(store.busy)}
    private var exitButton:some View {Button {leaving=true} label:{Label("Salir",systemImage:"rectangle.portrait.and.arrow.right")}.casinoButton(color:.white).disabled(store.busy)}
}


struct DemoCard:Decodable,Identifiable {
    let id:String
    let name:String
    let last4:String
    let balance:Int
    let active:Bool
    var label:String {"\(name) •••• \(last4)"}
}
struct WalletMovement:Decodable,Identifiable {
    let id:String
    let cardId:String?
    let kind:String
    let amount:Int
    let balanceAfter:Int
    let description:String
    let sourceLabel:String
    let createdAt:String
}
struct DemoWallet:Decodable {
    let balance:Int
    let cards:[DemoCard]
    let movements:[WalletMovement]
    let isSimulated:Bool
    var activeCards:[DemoCard] {cards.filter(\.active)}
}
struct WalletUpdate:Decodable {let wallet:DemoWallet}


struct ServerSettingsView:View {
    @EnvironmentObject var store:AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var address=""
    @State private var message:String?
    var body:some View {
        NavigationStack {
            Form {
                Section("Servidor HTTPS") {
                    TextField("https://IP-del-Mac:8443",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Usa la dirección actual del Mac en la misma red que el iPhone.").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button("Guardar y volver al ingreso") {
                        do {try store.configure(address);dismiss()} catch {message=error.localizedDescription}
                    }
                } footer:{Text("Si cambias la dirección, la sesión local se cerrará. Los pedidos, tarjetas y saldos siguen guardados en el servidor. El carrito pendiente se vaciará.")}
                if let message {Text(message).foregroundStyle(.red)}
            }.navigationTitle("Conexión").navigationBarTitleDisplayMode(.inline)
                .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cerrar") {dismiss()}}}
                .onAppear {address=store.server}
        }
    }
}
