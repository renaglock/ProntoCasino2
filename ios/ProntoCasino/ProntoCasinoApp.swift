import SwiftUI

@main
struct ProntoCasinoApp: App {
    @StateObject private var store = AppStore()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store).tint(Color("InstitutionalBlue"))
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Group {
            if store.restoring { ProgressView("Preparando Pronto Casino…") }
            else if store.user == nil { LoginView() }
            else { MainTabs() }
        }
        .task { await store.restore() }
        .task(id: "\(store.user?.id ?? "")-\(phase == .active)") {
            if store.user != nil && phase == .active { await store.live() }
        }
        .alert("Pronto Casino",isPresented:Binding(get:{store.error != nil},set:{if !$0 {store.error=nil}})) {
            Button("Entendido",role:.cancel) {store.error=nil}
        } message: {Text(store.error ?? "")}
    }
}

struct LoginView: View {
    @EnvironmentObject var store:AppStore
    @State private var email="renato@uct.cl"
    @State private var password="Renato2026!"
    @State private var server=""
    @State private var reveal=false
    @FocusState private var editing:Bool
    var body:some View {
        ScrollView {
            VStack(spacing:24) {
                VStack(spacing:12) {
                    Image("ProntoLogo").resizable().scaledToFit().frame(width:100,height:100).clipShape(RoundedRectangle(cornerRadius:22)).accessibilityLabel("Pronto Casino")
                    Text("PRONTO CASINO UCT").font(.largeTitle.bold()).foregroundStyle(CasinoStyle.blue).multilineTextAlignment(.center)
                    Text("Universidad Católica de Temuco").font(.headline).foregroundStyle(.cyan)
                    Text("Casino Central · Campus San Juan Pablo II\nPedidos y Comandas sin Filas").foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding(.vertical,20)
                VStack(alignment:.leading,spacing:20) {
                    Text("Ingreso al Sistema").font(.title2.bold()).foregroundStyle(CasinoStyle.blue)
                    Text("Ingresa tu correo institucional y contraseña").foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:8) {
                        Text("Correo institucional").font(.caption)
                        HStack {Image(systemName:"envelope");TextField("Correo",text:$email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().focused($editing).accessibilityIdentifier("login.email")}
                    }.padding(12).background(.quaternary,in:RoundedRectangle(cornerRadius:12))
                    VStack(alignment:.leading,spacing:8) {
                        Text("Contraseña").font(.caption)
                        HStack {
                            Image(systemName:"lock")
                            Group {if reveal {TextField("Contraseña",text:$password)} else {SecureField("Contraseña",text:$password)}}.textContentType(.password).focused($editing).accessibilityIdentifier("login.password")
                            Button {reveal.toggle()} label:{Image(systemName:reveal ? "eye.slash" : "eye")}.accessibilityLabel(reveal ? "Ocultar contraseña" : "Mostrar contraseña")
                        }
                    }.padding(12).background(.quaternary,in:RoundedRectangle(cornerRadius:12))
                    Button {editing=false;Task {await store.login(email:email,password:password,address:server)}} label:{Label("Iniciar Sesión Institucional",systemImage:"rectangle.portrait.and.arrow.right").frame(maxWidth:.infinity).padding(.vertical,8)}.casinoButton(prominent:true).accessibilityIdentifier("login.submit")
                    Button {editing=false;Task {await store.guest(address:server)}} label:{Label("Continuar como Invitado (Sin Registro)",systemImage:"person").frame(maxWidth:.infinity).padding(.vertical,8)}.casinoButton()
                    if store.busy {ProgressView().frame(maxWidth:.infinity)}
                }.casinoCard().disabled(store.busy)
                VStack(spacing:8) {
                    Text("Conexión segura de pruebas").font(.headline).foregroundStyle(CasinoStyle.blue)
                    Text("Acceso HTTPS · pagos simulados").foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity).casinoCard()
                DisclosureGroup("Configuración y cuentas demo") {
                    VStack(spacing:12) {
                        TextField("Servidor HTTPS",text:$server).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        HStack {
                            Button("Estudiante") {email="renato@uct.cl";password="Renato2026!"}
                            Button("Cajero") {email="cristian@uct.cl";password="Cristian2026!"}
                            Button("Admin") {email="admin@uct.cl";password="Admin2026!"}
                        }.font(.subheadline)
                    }.padding(.top)
                }.padding()
            }.padding(18).frame(maxWidth:650).frame(maxWidth:.infinity)
        }.background(CasinoStyle.background).scrollDismissesKeyboard(.interactively).onAppear {server=store.server}
    }
}

struct MainTabs:View {
    @EnvironmentObject var store:AppStore
    var body:some View {
        VStack(spacing:0) {
            CasinoHeader()
            TabView {
                NavigationStack {CatalogView()}.tabItem {Label("Menús",systemImage:"fork.knife")}
                NavigationStack {OrdersView()}.tabItem {Label("Reservas",systemImage:"receipt")}
                if store.user?.isStaff != true {
                    CartView().tabItem {Label("Carrito",systemImage:"cart.fill")}.badge(store.cartCount)
                }
                if store.user?.isStaff == true {
                    NavigationStack {CashierView()}.tabItem {Label("Caja",systemImage:"banknote.fill")}
                }
                if store.user?.role == "admin" {
                    NavigationStack {AdminDashboardView()}.tabItem {Label("Admin",systemImage:"person.crop.circle.fill")}
                }
            }
        }.background(CasinoStyle.background)
    }
}

struct AccountView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            if let user=store.user {
                Section {
                    Label(user.name,systemImage:"person.crop.circle.fill").font(.headline)
                    Text(user.email)
                    Text(user.roleLabel).foregroundStyle(.secondary)
                }
                if user.isStaff {
                    Section("Operación") {
                        NavigationLink {CashierView()} label: {Label("Caja y cocina",systemImage:"qrcode.viewfinder")}
                        if user.role == "admin" {
                            NavigationLink {AdminDashboardView()} label: {Label("Panel de administración",systemImage:"chart.bar.xaxis")}
                        }
                    }
                }
            }
            Section {
                Label(store.connected ? "Actualización en vivo" : "Reconectando…",systemImage:store.connected ? "wifi" : "wifi.slash")
                Text("Todos los pagos de esta versión son simulados.").font(.footnote).foregroundStyle(.secondary)
                Button("Cerrar sesión",role:.destructive) {Task {await store.logout()}}.disabled(store.busy)
            }
        }.navigationTitle("Cuenta")
    }
}
