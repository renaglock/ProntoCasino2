import SwiftUI

struct WalletView:View {
    @EnvironmentObject var store:AppStore
    @State private var adding=false
    @State private var recharging=false
    @State private var removing:DemoCard?
    @State private var message:String?
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Label("Mi billetera",systemImage:"creditcard.fill").font(.title2.bold()).foregroundStyle(CasinoStyle.blue)
                Text("DEMOSTRACIÓN · Sin dinero real").font(.caption.bold()).foregroundStyle(.orange)
                if let wallet=store.wallet {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Saldo de la cuenta").font(.headline)
                        Text(money(wallet.balance)).font(.largeTitle.bold()).foregroundStyle(CasinoStyle.blue)
                        Button {recharging=true} label:{Label("Añadir saldo",systemImage:"plus.circle.fill").frame(maxWidth:.infinity)}
                            .casinoButton(prominent:true).disabled(wallet.activeCards.isEmpty || store.busy)
                        Text("Recarga desde una de tus tarjetas demo.").font(.caption).foregroundStyle(.secondary)
                    }.casinoCard()
                    HStack {Text("Mis tarjetas").font(.headline);Spacer();Button {adding=true} label:{Label("Agregar",systemImage:"plus")}.casinoButton().disabled(store.busy)}
                    ForEach(wallet.activeCards) {card in
                        VStack(alignment:.leading,spacing:14) {
                            HStack {Image(systemName:"creditcard.fill");Text(card.name).bold();Spacer();Text("DEMO").font(.caption.bold()).padding(6).background(.white.opacity(0.15),in:Capsule())}
                            Text("••••  \(card.last4)").font(.title2.monospaced())
                            Text("Disponible: \(money(card.balance))").font(.headline)
                            Button(role:.destructive) {removing=card} label:{Label("Eliminar tarjeta",systemImage:"trash")}
                                .buttonStyle(.bordered).tint(.white).disabled(store.busy)
                        }.padding(20).frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(.white)
                            .background(LinearGradient(colors:[CasinoStyle.navy,Color(red:0.07,green:0.37,blue:0.64)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:24))
                    }
                    if wallet.activeCards.isEmpty {Text("Agrega una tarjeta demo para pagar o recargar tu cuenta.").foregroundStyle(.secondary)}
                    if wallet.cards.contains(where:{!$0.active}) {
                        DisclosureGroup("Tarjetas eliminadas") {
                            VStack(alignment:.leading,spacing:12) {
                                ForEach(wallet.cards.filter {!$0.active}) {card in
                                    VStack(alignment:.leading,spacing:4) {Text(card.label).font(.subheadline.bold());Text("Saldo demo: \(money(card.balance))").font(.subheadline)}
                                }
                                Text("Conservan el saldo y reciben devoluciones de sus compras anteriores, pero no pueden usarse para pagar ni recargar.").font(.caption).foregroundStyle(.secondary)
                            }.padding(.top,10)
                        }.casinoCard()
                    }
                    Text("Movimientos").font(.headline).foregroundStyle(CasinoStyle.blue)
                    Text("Últimos 100 movimientos de tu cuenta y tarjetas.").font(.caption).foregroundStyle(.secondary)
                    ForEach(wallet.movements) {movement in
                        VStack(alignment:.leading,spacing:6) {
                            HStack(alignment:.top) {Text(movement.description).font(.subheadline.bold());Spacer();Text((movement.amount>0 ? "+" : "")+money(movement.amount)).font(.subheadline.bold()).foregroundStyle(movement.amount>=0 ? .green : .primary)}
                            Text(movement.sourceLabel).font(.caption).foregroundStyle(.secondary)
                            Text("Saldo posterior: \(money(movement.balanceAfter))").font(.caption).foregroundStyle(.secondary)
                            Text(displayDate(movement.createdAt)).font(.caption2).foregroundStyle(.secondary)
                        }.casinoCard()
                    }
                } else {ProgressView("Cargando billetera…");Button("Reintentar") {Task {await store.refresh()}}}
                if let message {Text(message).foregroundStyle(.red)}
            }.padding(16)
        }.background(CasinoStyle.background).navigationTitle("Billetera").navigationBarTitleDisplayMode(.inline)
            .refreshable {await store.refresh()}
            .sheet(isPresented:$adding) {AddDemoCardView()}
            .sheet(isPresented:$recharging) {TopUpView()}
            .confirmationDialog("¿Eliminar esta tarjeta demo?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),titleVisibility:.visible,presenting:removing) {card in
                Button("Eliminar tarjeta",role:.destructive) {
                    Task {do {try await store.removeDemoCard(card);message=nil} catch {message=error.localizedDescription}}
                }
            } message:{_ in Text("Dejará de estar disponible para compras y recargas. Su saldo y las devoluciones seguirán visibles en Tarjetas eliminadas.")}
    }
    private func displayDate(_ text:String)->String {
        let formatter=ISO8601DateFormatter();formatter.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        return formatter.date(from:text)?.formatted(date:.abbreviated,time:.shortened) ?? text
    }
}

struct AddDemoCardView:View {
    @EnvironmentObject var store:AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name="Tarjeta demo"
    @State private var key=UUID().uuidString
    @State private var message:String?
    var body:some View {
        NavigationStack {
            Form {
                Section("Tarjeta ficticia") {
                    TextField("Nombre de la tarjeta",text:$name).accessibilityIdentifier("wallet.cardName")
                    LabeledContent("Saldo inicial",value:money(10000))
                    Text("La app genera una tarjeta de demostración. No ingreses números de tarjetas reales ni códigos de seguridad.").font(.footnote).foregroundStyle(.secondary)
                }
                if let message {Section {Text(message).foregroundStyle(.red)}}
                Button {Task {
                    do {try await store.addDemoCard(name:name.trimmingCharacters(in:.whitespacesAndNewlines),key:key);dismiss()}
                    catch {message=error.localizedDescription}
                }} label:{HStack {Text("Agregar tarjeta demo");Spacer();if store.busy {ProgressView()}}}
                    .disabled(store.busy || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.count>40)
            }.disabled(store.busy).navigationTitle("Agregar tarjeta").navigationBarTitleDisplayMode(.inline)
                .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cerrar") {dismiss()}.disabled(store.busy)}}
                .interactiveDismissDisabled(store.busy).onChange(of:name) {_,_ in key=UUID().uuidString}
        }
    }
}

struct TopUpView:View {
    @EnvironmentObject var store:AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var cardId=""
    @State private var amount="3000"
    @State private var key=UUID().uuidString
    @State private var showingFeedback=false
    @State private var feedback=TransactionFeedback.processing
    @State private var succeeded=false
    @State private var chargedAmount=0
    private var cards:[DemoCard] {store.wallet?.activeCards ?? []}
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Saldo de la cuenta",value:money(store.wallet?.balance ?? 0))
                    Picker("Desde tarjeta",selection:$cardId) {
                        Text("Selecciona una tarjeta").tag("")
                        ForEach(cards) {card in Text("\(card.label) · \(money(card.balance))").tag(card.id)}
                    }
                    TextField("Monto en pesos",text:$amount).keyboardType(.numberPad).accessibilityIdentifier("wallet.topupAmount")
                    if let card=cards.first(where:{$0.id==cardId}),let value=Int(amount),value>card.balance {
                        Text("Saldo insuficiente en esta tarjeta.").foregroundStyle(.red)
                    }
                } header:{Text("Añadir saldo")} footer:{Text("El monto se descuenta de la tarjeta demo y se abona a tu cuenta. No es dinero real.")}
                Button("Recargar cuenta") {startTopUp()}.casinoButton(prominent:true)
                    .disabled(store.busy || cards.allSatisfy {$0.id != cardId} || (Int(amount) ?? 0)<=0 || (Int(amount) ?? 0)>1000000)
                    .accessibilityIdentifier("wallet.topupConfirm")
            }.navigationTitle("Añadir saldo").navigationBarTitleDisplayMode(.inline)
                .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cerrar") {dismiss()}.disabled(store.busy)}}
                .interactiveDismissDisabled(store.busy)
                .onAppear {if cardId.isEmpty {cardId=cards.first?.id ?? ""}}
                .onChange(of:cardId) {_,_ in key=UUID().uuidString}
                .onChange(of:amount) {_,_ in key=UUID().uuidString}
                .fullScreenCover(isPresented:$showingFeedback,onDismiss:{if succeeded {dismiss()}}) {
                    TransactionFeedbackView(state:feedback,amount:chargedAmount,successTitle:"Saldo añadido",actionTitle:"Volver a billetera") {showingFeedback=false}
                }
        }
    }
    private func startTopUp() {
        guard let value=Int(amount) else {return}
        chargedAmount=value;succeeded=false;feedback = .processing;showingFeedback=true
        Task {
            do {
                try await store.topUp(cardId:cardId,amount:value,key:key)
                try? await Task.sleep(for:.milliseconds(600))
                succeeded=true;feedback = .success("El saldo de tu cuenta ya está actualizado.")
            } catch {feedback = .failure(transactionError(error))}
        }
    }
}

enum TransactionFeedback {
    case processing
    case success(String)
    case failure(String)
    var phase:Int {switch self {case .processing:0;case .success:1;case .failure:2}}
}

func transactionError(_ error:Error)->String {
    if let apiError=error as? APIError,apiError.status>0 && apiError.status<500 {return apiError.message}
    return "No pudimos confirmar el resultado. Vuelve a intentar con los mismos datos para comprobar la operación sin duplicarla."
}

struct TransactionFeedbackView:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state:TransactionFeedback
    let amount:Int
    let successTitle:String
    let actionTitle:String
    let close:()->Void
    var body:some View {
        VStack(spacing:24) {
            Spacer()
            switch state {
            case .processing:
                ProgressView().controlSize(.large).scaleEffect(1.5).padding(24)
                Text("Procesando…").font(.title.bold())
                Text("Confirmando la operación de demostración.").foregroundStyle(.secondary)
            case .success(let message):
                Image(systemName:"checkmark.circle.fill").font(.system(size:80)).foregroundStyle(.green).transition(reduceMotion ? .opacity : .scale.combined(with:.opacity))
                Text(successTitle).font(.title.bold()).accessibilityIdentifier("payment.success")
                Text(message).foregroundStyle(.secondary)
            case .failure(let message):
                Image(systemName:"exclamationmark.circle.fill").font(.system(size:72)).foregroundStyle(.orange)
                Text("Revisa tu pago").font(.title.bold())
                Text(message).foregroundStyle(.secondary).accessibilityIdentifier("payment.error")
            }
            Text(money(amount)).font(.largeTitle.bold()).foregroundStyle(CasinoStyle.blue)
            Text("DEMO · Sin cobros reales").font(.caption.bold()).foregroundStyle(.secondary)
            Spacer()
            if state.phase != 0 {
                Button(state.phase==1 ? actionTitle : "Volver") {close()}.frame(maxWidth:.infinity).casinoButton(prominent:true).controlSize(.large)
            }
        }.multilineTextAlignment(.center).padding(28).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(CasinoStyle.background).interactiveDismissDisabled()
            .animation(reduceMotion ? nil : .spring(response:0.4,dampingFraction:0.8),value:state.phase)
    }
}
