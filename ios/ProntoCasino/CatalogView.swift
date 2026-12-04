import SwiftUI

struct CatalogView:View {
    @EnvironmentObject var store:AppStore
    @State private var category="Todos"
    var shown:[Product] {store.products.filter {$0.active && (category=="Todos" || (category=="Ofertas" ? $0.isOffer : $0.category==category))}}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                ReadyOrdersNotice()
                HStack {Text("CASINO CENTRAL UCT").font(.headline);Spacer();Text(store.user?.roleLabel ?? "Invitado").font(.subheadline.bold()).foregroundStyle(.cyan)}.casinoCard()
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:10) {
                        ForEach(["Todos","Ofertas"]+store.categories,id:\.self) {name in
                            Button {category=name} label:{Label(CasinoStyle.short(name),systemImage:name=="Ofertas" ? "tag.fill" : "fork.knife").padding(.vertical,4)}
                                .casinoButton(prominent:category==name,color:name=="Ofertas" ? CasinoStyle.green : CasinoStyle.blue)
                        }
                    }.padding(.vertical,4)
                }
                Text("Selecciona tus platos de hoy y retira en casino sin hacer filas.").foregroundStyle(.secondary)
                Text("\(category) (\(shown.count) platos)").font(.headline).foregroundStyle(category=="Ofertas" ? CasinoStyle.green : CasinoStyle.blue).frame(maxWidth:.infinity)
                if shown.isEmpty {ContentUnavailableView("Sin platos disponibles",systemImage:"fork.knife")}
                LazyVStack(spacing:12) {ForEach(shown) {ProductCard(product:$0)}}
            }.padding(16)
        }.background(CasinoStyle.background).toolbar(.hidden,for:.navigationBar)
            .refreshable {await store.refresh()}

    }
}

struct ProductCard:View {
    @EnvironmentObject var store:AppStore
    let product:Product
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.top) {
                if product.isOffer {Image(systemName:"tag.fill").foregroundStyle(CasinoStyle.green)}
                Text(product.name).font(.headline).foregroundStyle(CasinoStyle.blue)
                Spacer(minLength:4)
                VStack(alignment:.trailing) {
                    if product.isOffer {Text(money(product.price)).strikethrough().font(.caption).foregroundStyle(.secondary)}
                    Text(money(product.sellingPrice)).font(.headline).foregroundStyle(product.isOffer ? .red : CasinoStyle.blue)
                }
            }
            if product.isOffer {
                Label("OFERTA: \(product.offerLabel?.isEmpty == false ? product.offerLabel! : "Precio especial")",systemImage:"tag.fill")
                    .font(.caption.bold()).padding(8).frame(maxWidth:.infinity,alignment:.leading).background(CasinoStyle.green,in:RoundedRectangle(cornerRadius:10)).foregroundStyle(.white)
            }
            HStack {
                Text(product.category).font(.caption.bold()).padding(6).background(CasinoStyle.category(product.category).opacity(0.1),in:RoundedRectangle(cornerRadius:8)).foregroundStyle(CasinoStyle.category(product.category))
                Spacer();Text(product.stock == 0 ? "Agotado" : "\(product.stock) disp.").font(.caption.bold()).foregroundStyle(CasinoStyle.green)
            }
            Text(product.ingredients.isEmpty ? product.description : product.ingredients).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            if store.user?.isStaff != true {
                HStack {Spacer();Button {store.setQuantity(product,(store.cart[product.id] ?? 0)+1)} label:{Label(product.stock == 0 ? "Agotado" : "Agregar",systemImage:product.stock == 0 ? "minus.circle" : "plus").padding(.horizontal,12)}.casinoButton(prominent:true,color:product.isOffer ? CasinoStyle.green : CasinoStyle.blue).disabled(product.stock <= (store.cart[product.id] ?? 0) || (store.cart[product.id] ?? 0)>=50 || store.busy).accessibilityIdentifier("add.\(product.id)")}
            }
        }.casinoCard(offer:product.isOffer)
    }
}

struct CartView: View {
    @EnvironmentObject var store:AppStore
    @State private var createdOrder:Order?
    @State private var completedOrder:Order?
    @State private var selection="wallet"
    @State private var recharging=false
    @State private var showingFeedback=false
    @State private var feedback=TransactionFeedback.processing
    @State private var chargedAmount=0
    private var cards:[DemoCard] {store.wallet?.activeCards ?? []}
    private var selectedBalance:Int {selection=="wallet" ? (store.wallet?.balance ?? 0) : (cards.first {$0.id==selection}?.balance ?? 0)}
    var body:some View {
        NavigationStack {
            List {
                if store.cart.isEmpty {ContentUnavailableView("Tu carrito está vacío",systemImage:"cart")}
                ForEach(store.products.filter {(store.cart[$0.id] ?? 0)>0}) {p in
                    VStack(alignment:.leading,spacing:8) {
                        Text(p.name).font(.headline)
                        Text(money(p.sellingPrice*(store.cart[p.id] ?? 0)))
                        Stepper("Cantidad: \(store.cart[p.id] ?? 0)",value:Binding(get:{store.cart[p.id] ?? 0},set:{store.setQuantity(p,$0)}),in:0...max(0,min(p.stock,50))).disabled(store.busy)
                        if (store.cart[p.id] ?? 0)>p.stock {Text("El stock cambió. Ajusta la cantidad.").foregroundStyle(.red)}
                    }.padding(.vertical,4)
                }
                if !store.cart.isEmpty {
                    Section("Indicaciones para tu pedido (opcional)") {
                        TextField("Ej.: sin azúcar, sin cebolla o salsa aparte",text:$store.cartNote,axis:.vertical)
                            .lineLimit(3...6).accessibilityIdentifier("cart.note")
                        Text("\(store.cartNote.unicodeScalars.count)/500 caracteres")
                            .font(.caption).foregroundStyle(store.cartNote.unicodeScalars.count>500 ? Color.red : Color.secondary)
                    }
                    Section("Medio de pago") {
                        if let wallet=store.wallet {
                            Picker("Pagar con",selection:$selection) {
                                Text("Cuenta · \(money(wallet.balance))").tag("wallet")
                                ForEach(cards) {card in Text("\(card.label) · \(money(card.balance))").tag(card.id)}
                            }.accessibilityIdentifier("cart.paymentMethod")
                            LabeledContent("Disponible",value:money(selectedBalance))
                            if selectedBalance<store.total {Text("Saldo insuficiente. Recarga tu cuenta o cambia de medio de pago.").font(.subheadline).foregroundStyle(.red)}
                            Button {recharging=true} label:{Label("Añadir saldo a mi cuenta",systemImage:"plus.circle")}.disabled(cards.isEmpty || store.busy)
                            NavigationLink {WalletView()} label:{Label("Administrar tarjetas y saldo",systemImage:"creditcard")}
                        } else {ProgressView("Cargando medios de pago…")}
                    }
                    Section {
                        LabeledContent("Total",value:money(store.total)).font(.headline)
                        Label("Pago simulado — sin cobro real",systemImage:"testtube.2").font(.footnote)
                        Button {pay()} label:{Text("Pagar y reservar comanda").frame(maxWidth:.infinity)}
                            .casinoButton(prominent:true).disabled(store.cartNote.unicodeScalars.count>500 || store.busy || store.wallet==nil || (selection != "wallet" && cards.allSatisfy {$0.id != selection})).accessibilityIdentifier("cart.confirm")
                    } footer:{Text("El servidor verificará saldo, precio y disponibilidad antes de confirmar.")}
                }
            }.scrollContentBackground(.hidden).background(CasinoStyle.background).navigationTitle("Tu carrito")
                .disabled(store.busy)
                .toolbar {ToolbarItem(placement:.topBarTrailing) {Button("Vaciar",systemImage:"trash") {store.emptyCart()}.disabled(store.busy || store.cart.isEmpty)}}
                .sheet(isPresented:$recharging) {TopUpView()}
                .sheet(item:$createdOrder) {o in NavigationStack {OrderDetailView(initial:o).toolbar {ToolbarItem(placement:.confirmationAction) {Button("Cerrar") {createdOrder=nil}}}}}
                .fullScreenCover(isPresented:$showingFeedback,onDismiss:{if let completedOrder {createdOrder=completedOrder;self.completedOrder=nil}}) {
                    TransactionFeedbackView(state:feedback,amount:chargedAmount,successTitle:"¡Pago listo!",actionTitle:"Ver comanda y QR") {showingFeedback=false}
                }
                .onChange(of:cards.map(\.id)) {_,ids in if selection != "wallet" && !ids.contains(selection) {selection="wallet"}}
        }
    }
    private func pay() {
        chargedAmount=store.total;completedOrder=nil;feedback = .processing;showingFeedback=true
        Task {
            do {
                let result=try await store.checkout(paymentMethod:selection=="wallet" ? "wallet" : "card",cardId:selection=="wallet" ? nil : selection)
                chargedAmount=result.total;completedOrder=result
                try? await Task.sleep(for:.milliseconds(600))
                feedback = .success("Comanda #\(result.displayCode) confirmada. El saldo se descontó de \(result.payment.sourceLabel).")
            } catch {feedback = .failure(transactionError(error));try? await store.reload()}
        }
    }
}
