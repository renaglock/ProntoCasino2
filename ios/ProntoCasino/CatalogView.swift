import SwiftUI

struct CatalogView:View {
    @EnvironmentObject var store:AppStore
    @State private var category="Todos"
    var shown:[Product] {store.products.filter {$0.active && (category=="Todos" || (category=="Ofertas" ? $0.isOffer : $0.category==category))}}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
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
                Spacer();Text("\(product.stock) disp.").font(.caption.bold()).foregroundStyle(CasinoStyle.green)
            }
            Text(product.ingredients.isEmpty ? product.description : product.ingredients).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            if store.user?.isStaff != true {
                HStack {Spacer();Button {store.setQuantity(product,(store.cart[product.id] ?? 0)+1)} label:{Label("Agregar",systemImage:"plus").padding(.horizontal,12)}.casinoButton(prominent:true,color:product.isOffer ? CasinoStyle.green : CasinoStyle.blue).disabled(product.stock <= (store.cart[product.id] ?? 0) || (store.cart[product.id] ?? 0)>=50 || store.busy).accessibilityIdentifier("add.\(product.id)")}
            }
        }.casinoCard(offer:product.isOffer)
    }
}

struct CartView: View {
    @EnvironmentObject var store: AppStore
    @State private var createdOrder:Order?
    var body: some View {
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
                    Section {
                        LabeledContent("Total",value:money(store.total)).font(.headline)
                        Label("Pago simulado — sin cobro real",systemImage:"testtube.2").font(.footnote)
                        Button {
                            Task {if await store.checkout() {createdOrder=store.lastCreated;store.lastCreated=nil}}
                        } label: {HStack {Text("Confirmar pedido");Spacer();if store.busy {ProgressView()}}}
                            .casinoButton(prominent:true).disabled(store.busy).accessibilityIdentifier("cart.confirm")
                    } footer: {Text("El servidor verificará el precio y la disponibilidad al confirmar.")}
                }
            }.scrollContentBackground(.hidden).background(CasinoStyle.background).navigationTitle("Tu carrito")
                .toolbar {ToolbarItem(placement:.topBarTrailing) {Button("Vaciar",systemImage:"trash") {store.emptyCart()}.disabled(store.busy || store.cart.isEmpty)}}
                .sheet(item:$createdOrder) {o in NavigationStack {OrderDetailView(initial:o).toolbar {ToolbarItem(placement:.confirmationAction) {Button("Cerrar") {createdOrder=nil}}}}}
        }
    }
}
