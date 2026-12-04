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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingLaunch=true
    var body: some View {
        ZStack {
            Group {
                if store.restoring {ProgressView("Preparando Pronto Casino…").frame(maxWidth:.infinity,maxHeight:.infinity).background(CasinoStyle.background)}
                else if store.user == nil {LoginView()}
                else {MainTabs()}
            }.accessibilityHidden(showingLaunch)
            if showingLaunch {LaunchAnimationView().transition(.opacity).zIndex(1)}
        }
        .onChange(of:phase,initial:true) {_,value in store.appActive=value == .active}
        .task {await store.restore()}
        .task {
            do {try await Task.sleep(for:.milliseconds(reduceMotion ? 250 : 1400))} catch {return}
            withAnimation(.easeOut(duration:reduceMotion ? 0.15 : 0.3)) {showingLaunch=false}
        }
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
    @State private var email=""
    @State private var password=""
    @State private var server=""
    @State private var registering = false
    @State private var reveal=false
    @State private var configuringServer=false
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
                    Button {editing=false;Task {await store.login(email:email,password:password,address:server)}} label:{Label("Iniciar Sesión Institucional",systemImage:"rectangle.portrait.and.arrow.right").frame(maxWidth:.infinity).padding(.vertical,8)}.casinoButton(prominent:true).disabled(email.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || password.isEmpty).accessibilityIdentifier("login.submit")
                    Button {
                        editing = false
                        registering = true
                    } label: {
                        Label("Crear cuenta de estudiante", systemImage: "person.badge.plus")
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                    }.casinoButton().accessibilityIdentifier("login.register")
                    Button {editing=false;Task {await store.guest(address:server)}} label:{Label("Continuar como Invitado (Sin Registro)",systemImage:"person").frame(maxWidth:.infinity).padding(.vertical,8)}.casinoButton()
                    if store.busy {ProgressView().frame(maxWidth:.infinity)}
                }.casinoCard().disabled(store.busy)
                VStack(spacing:8) {
                    Text("Conexión segura de pruebas").font(.headline).foregroundStyle(CasinoStyle.blue)
                    Text("Acceso HTTPS · pagos simulados").foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity).casinoCard()
                Button {configuringServer=true} label:{Label("Configurar servidor",systemImage:"network")}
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
            .sheet(isPresented: $registering) { RegistrationView(server: server) }
            .sheet(isPresented:$configuringServer,onDismiss:{server=store.server}) {ServerSettingsView()}
    }
}

private struct RegistrationView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var message: String?
    let server: String

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var validEmail: Bool {
        let parts = address.components(separatedBy: "@")
        guard parts.count == 2, parts[1] == "uct.cl", parts[0].count <= 64 else { return false }
        let atom = #"[a-z0-9!#$%&'*+/=?^_`{|}~-]+"#
        return parts[0].range(of: "^" + atom + "(?:\\." + atom + ")*$", options: .regularExpression) != nil
    }
    private var canSubmit: Bool {
        let length = name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        return (1...100).contains(length) && validEmail && (8...256).contains(password.unicodeScalars.count)
            && password == confirmation && !store.busy
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Datos de estudiante") {
                    TextField("Nombre", text: $name)
                        .textContentType(.name).accessibilityIdentifier("register.name")
                    TextField("Correo institucional", text: $email)
                        .textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("register.email")
                    if !email.isEmpty && !validEmail {
                        Text("Ingresa un correo válido del dominio @uct.cl.").foregroundStyle(.red)
                    }
                }
                Section {
                    SecureField("Contraseña", text: $password)
                        .textContentType(.newPassword).accessibilityIdentifier("register.password")
                    SecureField("Repite la contraseña", text: $confirmation)
                        .textContentType(.newPassword).accessibilityIdentifier("register.confirmation")
                    if !confirmation.isEmpty && confirmation != password {
                        Text("Las contraseñas deben coincidir.").foregroundStyle(.red)
                    }
                } footer: {
                    Text("Usa entre 8 y 256 caracteres.")
                }
                Section {
                    if let message { Text(message).foregroundStyle(.red) }
                    Button {
                        Task {
                            message = nil
                            do {
                                try await store.register(name: name, email: address, password: password, address: server)
                                dismiss()
                            } catch { message = error.localizedDescription }
                        }
                    } label: {
                        Label("Crear cuenta", systemImage: "person.badge.plus")
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                    }.casinoButton(prominent: true).disabled(!canSubmit).accessibilityIdentifier("register.submit")
                }
            }
            .disabled(store.busy)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(store.busy)
            .navigationTitle("Registro de estudiante")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() }.disabled(store.busy) }
            }
        }
    }
}

struct MainTabs:View {
    @EnvironmentObject var store:AppStore
    @State private var noticeOrder:Order?
    var body:some View {
        VStack(spacing:0) {
            CasinoHeader()
            if let notice=store.notices.first {
                OrderNoticeBanner(notice:notice) {
                    noticeOrder=store.orders.first {$0.id==notice.orderId}
                    store.dismissNotice(notice.id)
                }
            }
            TabView {
                NavigationStack {CatalogView()}.tabItem {Label("Menús",systemImage:"fork.knife")}
                NavigationStack {OrdersView()}.tabItem {Label("Reservas",systemImage:"receipt")}
                if store.user?.isStaff != true {
                    CartView().tabItem {Label("Carrito",systemImage:"cart.fill")}.badge(store.cartCount)
                    NavigationStack {WalletView()}.tabItem {Label("Billetera",systemImage:"creditcard.fill")}
                }
                if store.user?.isStaff == true {
                    NavigationStack {CashierView()}.tabItem {Label("Caja",systemImage:"banknote.fill")}
                }
                if store.user?.role == "admin" {
                    NavigationStack {AdminDashboardView()}.tabItem {Label("Admin",systemImage:"person.crop.circle.fill")}
                }
            }
        }.background(CasinoStyle.background)
            .sheet(item:$noticeOrder) {order in NavigationStack {
                OrderDetailView(initial:order).toolbar {ToolbarItem(placement:.confirmationAction) {Button("Cerrar") {noticeOrder=nil}}}
            }}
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


/// Brief brand reveal on cold launch, independent of network and session restoration.
struct LaunchAnimationView:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared=false
    var body:some View {
        ZStack {
            CasinoStyle.navy.ignoresSafeArea()
            Circle().stroke(.white.opacity(0.08),lineWidth:45).frame(width:280,height:280)
                .scaleEffect(reduceMotion ? 1 : (appeared ? 1.6 : 0.65)).opacity(appeared ? 0 : 1).accessibilityHidden(true)
            VStack(spacing:24) {
                Image("ProntoLogo").resizable().scaledToFit().frame(width:132,height:132)
                    .clipShape(RoundedRectangle(cornerRadius:30))
                    .shadow(color:.black.opacity(0.15),radius:20,y:12)
                    .scaleEffect(reduceMotion ? 1 : (appeared ? 1 : 0.72))
                    .rotationEffect(.degrees(reduceMotion ? 0 : (appeared ? 0 : -8)))
                    .accessibilityHidden(true)
                VStack(spacing:8) {
                    Text("PRONTO CASINO").font(.title.bold()).tracking(1.5)
                    Text("Tu almuerzo, a tu tiempo.").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }.opacity(reduceMotion || appeared ? 1 : 0)
                    .offset(y:reduceMotion ? 0 : (appeared ? 0 : 12))
            }.foregroundStyle(.white).padding(24)
        }.accessibilityElement(children:.combine).accessibilityLabel("Pronto Casino")
            .onAppear {
                if reduceMotion {appeared=true}
                else {withAnimation(.spring(response:0.65,dampingFraction:0.78)) {appeared=true}}
            }
    }
}
