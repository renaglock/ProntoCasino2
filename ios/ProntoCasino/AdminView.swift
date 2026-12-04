import SwiftUI
import UniformTypeIdentifiers

struct AdminView: View {
    @EnvironmentObject var store:AppStore
    @State private var creating=false
    var body: some View {
        List(store.products) {product in
            NavigationLink {ProductEditor(product:product)} label: {
                VStack(alignment:.leading,spacing:5) {
                    Text(product.name).font(.headline)
                    Text("\(money(product.price)) · Stock: \(product.stock) · \(product.active ? "Activo" : "Oculto")").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("Catálogo")
            .toolbar {ToolbarItem(placement:.topBarTrailing) {Button {creating=true} label: {Label("Nuevo plato",systemImage:"plus")}}}
            .sheet(isPresented:$creating) {NavigationStack {ProductEditor(product:nil)}}
            .refreshable {await store.refresh()}
    }
}

struct ProductEditor: View {
    @EnvironmentObject var store:AppStore
    @Environment(\.dismiss) private var dismiss
    let product:Product?
    @State private var name=""
    @State private var description=""
    @State private var ingredients=""
    @State private var category="Menú Normal"
    @State private var price=""
    @State private var unitCost=""
    @State private var stock="0"
    @State private var stockEdited=false
    private var validStock:Bool {Int(stock).map {(0...1_000_000).contains($0)} ?? false}
    @State private var active=true
    @State private var saving=false
    @State private var hasOffer=false
    @State private var offerPrice=""
    @State private var offerLabel=""
    var body: some View {
        Form {
            Section("Producto") {
                TextField("Nombre",text:$name)
                TextField("Descripción",text:$description,axis:.vertical)
                TextField("Ingredientes",text:$ingredients,axis:.vertical)
                Picker("Categoría",selection:$category) {
                    ForEach(Array(Set(store.categories+[category,"Menú Normal","Menú Ejecutivo","Menú Hipocalórico","Menú Vegetariano","Comidas Rápidas","Bebidas"])).sorted(),id:\.self) {Text($0).tag($0)}
                }
                TextField("Precio CLP",text:$price).keyboardType(.numberPad)
                TextField("Costo unitario CLP (opcional)",text:$unitCost).keyboardType(.numberPad)
                Toggle("Visible en menú",isOn:$active)
                Toggle("Oferta",isOn:$hasOffer)
                if hasOffer {TextField("Precio de oferta CLP",text:$offerPrice).keyboardType(.numberPad);TextField("Motivo de la oferta",text:$offerLabel)}
                LabeledContent("Stock disponible") {
                    TextField("Cantidad",text:Binding(get:{stock},set:{stock=$0;stockEdited=true}))
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing).accessibilityIdentifier("admin.stock")
                }
                if !validStock {Text("Ingresa un número entero entre 0 y 1.000.000.").foregroundStyle(.red)}
                else if stock=="0" {Text("Agotado").foregroundStyle(.secondary)}
                Button("Guardar producto") {Task {await save()}}.disabled(saving || !validStock || name.isEmpty || Int(price)==nil)
            }
        }.navigationTitle(product == nil ? "Nuevo plato" : "Editar plato")
            .navigationBarTitleDisplayMode(.inline).toolbar(.visible,for:.navigationBar)
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                if let product {stock=String(product.stock);name=product.name;description=product.description;ingredients=product.ingredients;category=product.category;price=String(product.price);unitCost=product.unitCost.map(String.init) ?? "";active=product.active;hasOffer=product.isOffer;offerPrice=product.offerPrice.map(String.init) ?? "";offerLabel=product.offerLabel ?? ""}
            }
            .toolbar {if product == nil {ToolbarItem(placement:.cancellationAction) {Button("Cerrar") {dismiss()}}}}
    }
    private func save() async {
        guard let amount=Int(price),amount>=0 else {return}
        saving=true;defer {saving=false}
        var body:[String:Any]=["name":name,"description":description,"ingredients":ingredients,"category":category,"price":amount,"active":active]
        do {
            if unitCost.isEmpty {
                body["unit_cost"]=NSNull()
            } else {
                guard let cost=Int(unitCost), (0...1_000_000).contains(cost) else {
                    throw APIError(status:0,message:"El costo unitario debe ser un entero entre 0 y 1.000.000.")
                }
                body["unit_cost"]=cost
            }
            if hasOffer {
                guard let offer=Int(offerPrice),offer>=0,offer<amount else {throw APIError(status:0,message:"La oferta debe ser menor al precio regular.")}
                body["offer_price"]=offer;body["offer_label"]=offerLabel
            } else {body["offer_price"]=NSNull();body["offer_label"]=""}
            if let product {
                if stockEdited, let quantity=Int(stock) {body["stock"]=quantity}
                let _:APIMessage=try await store.api.request("/admin/products/\(product.id)",method:"PATCH",body:body)
            } else {
                guard let quantity=Int(stock),quantity>=0 else {throw APIError(status:0,message:"Escribe un stock válido.")}
                body["stock"]=quantity
                let _:ProductID=try await store.api.request("/admin/products",method:"POST",body:body)
            }
            try await store.reload();dismiss()
        } catch {store.report(error)}
    }

}

struct AdminStatistics: Decodable {
    struct Category: Decodable, Identifiable {
        let name: String; let amount: Int; let quantity:Int
        var id: String {name}
    }
    struct RankedProduct: Decodable, Identifiable {
        let id: String; let name: String; let quantity: Int; let amount: Int
    }
    struct StatusCount: Decodable, Identifiable {
        let status: String; let count: Int
        var id: String {status}
        var label: String { ["pending":"Pendientes","confirmed":"En preparación","ready":"Listos","delivered":"Entregados","cancelled":"Anulados"][status] ?? status }
    }
    let totalOrders: Int
    let deliveredCount: Int
    let activeCount: Int
    let cancelledCount:Int
    let totalRefunded:Int
    let totalCollected: Int
    let averageTicket: Int
    let medianTicket:Int
    let standardDeviation:Int
    let unitsSold: Int
    let deliveryRate: Double
    let categories: [Category]
    let grossProfit:Int?
    let unitsMissingCost:Int
    let startDate:String
    let endDate:String
    let leastProducts:[RankedProduct]
    let topProducts: [RankedProduct]
    let statuses: [StatusCount]
}

struct AdminDashboardView: View {
    @EnvironmentObject var store:AppStore
    @State private var tab="Platos"
    @State private var period="today"
    @State private var anchor=Date()
    @State private var pdf:SalesDocument?
    @State private var exporting=false
    @State private var downloading=false
    @State private var exportName="Ventas"
    private var query:String {
        let components = Calendar(identifier:.gregorian).dateComponents([.year,.month,.day],from:anchor)
        let date = String(format:"%04d-%02d-%02d",components.year!,components.month!,components.day!)
        return "?period=\(period)&anchor=\(date)"
    }
    @State private var statistics:AdminStatistics?
    @State private var loadError:String?
    @State private var creating=false
    @State private var removing:Product?
    @State private var search=""
    @State private var filter="all"
    private var revision:String {store.orders.map {"\($0.id):\($0.status)"}.joined(separator:",")}
    private var history:[Order] {store.orders.filter {o in
        (filter=="all" || (filter=="active" ? o.isActive : o.status==filter)) &&
        (search.isEmpty || "\(o.displayCode) \(o.customerName) \(o.items.map(\.name).joined(separator:" "))".localizedCaseInsensitiveContains(search))
    }}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                ViewThatFits(in:.horizontal) {
                    HStack {Text("Administración Casino UCT").font(.title3.bold());Spacer();newButton}
                    VStack(alignment:.leading,spacing:12) {Text("Administración Casino UCT").font(.title3.bold());newButton}
                }.foregroundStyle(CasinoStyle.blue)
                HStack {
                    Button {tab="Platos"} label:{Label("Platos",systemImage:"fork.knife").frame(maxWidth:.infinity)}.casinoButton(prominent:tab=="Platos")
                    Button {tab="Historial"} label:{Label("Historial y Ventas",systemImage:"chart.bar.fill").frame(maxWidth:.infinity)}.casinoButton(prominent:tab=="Historial")
                }
                NavigationLink {CashierView()} label:{Label("Controlar caja y cocina",systemImage:"banknote.fill").frame(maxWidth:.infinity)}.casinoButton()
                if tab=="Platos" {products} else {sales}
            }.padding(16)
        }.background(CasinoStyle.background).toolbar(.hidden,for:.navigationBar)
            .refreshable {await store.refresh();await load()}
            .fileExporter(isPresented:$exporting,document:pdf,contentType:.pdf,defaultFilename:exportName) { result in
                if case .failure(let error)=result {store.report(error)}
                pdf=nil
            }
            .task(id:query+revision) {await load()}
            .sheet(isPresented:$creating) {NavigationStack {ProductEditor(product:nil)}}
            .confirmationDialog("¿Eliminar este plato del menú?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),titleVisibility:.visible) {
                Button("Eliminar del menú",role:.destructive) {if let p=removing {Task {await hide(p)}}}
            } message:{Text("Se ocultará para nuevas reservas. Los pedidos y las ventas anteriores se conservarán.")}
    }
    private var newButton:some View {Button {creating=true} label:{Label("Nuevo Plato",systemImage:"plus")}.casinoButton(prominent:true)}
    private var products:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Gestión de disponibilidad, precios y promociones del casino central.").foregroundStyle(.secondary)
            Text("Platos Registrados (\(store.products.count) platos)").font(.headline).foregroundStyle(.secondary).frame(maxWidth:.infinity)
            ForEach(store.products) {p in
                VStack(alignment:.leading,spacing:12) {
                    HStack(alignment:.top) {Text("[\(p.id)]").font(.caption.bold()).foregroundStyle(CasinoStyle.blue);Text(p.name).font(.headline);Spacer();Text(money(p.sellingPrice)).bold().foregroundStyle(.cyan)}
                    HStack {Text(p.category).font(.caption.bold()).padding(6).background(CasinoStyle.category(p.category).opacity(0.1),in:RoundedRectangle(cornerRadius:8)).foregroundStyle(CasinoStyle.category(p.category));Spacer();Text(p.active ? "\(p.stock) disp." : "Oculto").font(.caption.bold()).foregroundStyle(p.active ? CasinoStyle.green : .secondary)}
                    Text(p.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if p.isOffer {Label(p.offerLabel ?? "Oferta",systemImage:"tag.fill").font(.caption).foregroundStyle(CasinoStyle.green)}
                    HStack {
                        NavigationLink {ProductEditor(product:p)} label:{Label("Editar / Oferta",systemImage:"pencil").frame(maxWidth:.infinity)}.casinoButton()
                        Button(role:.destructive) {removing=p} label:{Label("Eliminar",systemImage:"trash")}.casinoButton(prominent:true,color:.red).disabled(!p.active)
                    }
                }.casinoCard()
            }
        }
    }
    private var sales:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Historial de ventas, estadísticas y auditoría de comandas.").foregroundStyle(.secondary)
            Picker("Período",selection:$period) {Text("Día").tag("today");Text("Semana").tag("week");Text("Mes").tag("month");Text("Todo").tag("all")}.pickerStyle(.segmented)
            if period != "all" {DatePicker("Fecha del período",selection:$anchor,in:...Date(),displayedComponents:.date)}
            if let loadError {Text(loadError).foregroundStyle(.red);Button("Reintentar") {Task {await load()}}}
            if let s=statistics {
                Button {Task {await exportPDF()}} label:{
                    Label(downloading ? "Preparando informe…" : "Exportar métricas en PDF",systemImage:"square.and.arrow.up")
                        .frame(maxWidth:.infinity,minHeight:44)
                }.casinoButton(prominent:true).disabled(downloading)
                VStack(alignment:.leading,spacing:14) {
                    Text(period=="all" ? "Hasta \(s.endDate)" : "\(s.startDate) al \(s.endDate)").font(.caption)
                    Text("Resumen Contable del Casino").font(.headline).foregroundStyle(CasinoStyle.blue)
                    Text(money(s.totalCollected)).font(.largeTitle.bold()).foregroundStyle(CasinoStyle.green)
                    Text("\(s.deliveredCount) entregados · Recaudación simulada").font(.subheadline).foregroundStyle(.secondary)
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:130))],spacing:12) {
                        metric("Ganancia bruta",s.grossProfit.map(money) ?? "Sin determinar",CasinoStyle.green)
                        metric("Ticket promedio",money(s.averageTicket),.cyan)
                        metric("Efectividad",String(format:"%.1f %%",s.deliveryRate),CasinoStyle.green)
                        metric("Despachados","\(s.unitsSold) un.",CasinoStyle.blue)
                        metric("Mediana",money(s.medianTicket),.cyan)
                        metric("Desviación estándar",money(s.standardDeviation),.orange)
                        metric("Pedidos activos","\(s.activeCount)",.teal)
                        metric("Anulados","\(s.cancelledCount)",.red)
                        metric("Devoluciones simuladas",money(s.totalRefunded),.orange)
                    }
                    if s.unitsMissingCost>0 {Text("Falta el costo de \(s.unitsMissingCost) unidades al vender.").font(.caption)}
                    Text("Pagos simulados · sin cobros reales. Ventas de pedidos entregados, según fecha de creación (hora de Chile).").font(.caption).foregroundStyle(.secondary)
                }.casinoCard()
                VStack(alignment:.leading,spacing:16) {
                    Text("Distribución de Ventas por Categoría").font(.headline).foregroundStyle(CasinoStyle.blue)
                    if s.categories.isEmpty {Text("Sin ventas entregadas en este período.").foregroundStyle(.secondary)}
                    ForEach(s.categories) {c in
                        VStack(alignment:.leading,spacing:8) {
                            Text(c.name).bold().foregroundStyle(CasinoStyle.category(c.name))
                            HStack {Text("\(c.quantity) un.");Spacer();Text(money(c.amount));Text(String(format:"(%.1f %%)",Double(c.amount)*100/Double(max(1,s.totalCollected))))}.font(.subheadline)
                            ProgressView(value:Double(c.amount),total:Double(max(1,s.totalCollected))).tint(CasinoStyle.category(c.name))
                        }
                    }
                }.casinoCard()
                VStack(alignment:.leading,spacing:16) {
                    Text("Top Platos Más Vendidos").font(.headline).foregroundStyle(CasinoStyle.blue)
                    ForEach(Array(s.topProducts.enumerated()),id:\.element.id) {i,p in
                        VStack(alignment:.leading,spacing:6) {
                            Text("[#\(i+1)] \(p.name)").font(.subheadline.bold())
                            HStack {Text("\(p.quantity) un.");Spacer();Text(money(p.amount)).foregroundStyle(CasinoStyle.green)}
                            ProgressView(value:Double(p.quantity),total:Double(max(1,s.topProducts.first?.quantity ?? 1))).tint(CasinoStyle.blue)
                        }
                    }
                    if s.topProducts.isEmpty {Text("El ranking aparecerá al entregar pedidos.").foregroundStyle(.secondary)}
                }.casinoCard()
                VStack(alignment:.leading,spacing:14) {
                    Text("Productos menos vendidos").font(.headline).foregroundStyle(CasinoStyle.blue)
                    ForEach(s.leastProducts) { product in
                        LabeledContent(product.name,value:"\(product.quantity) un.")
                    }
                }.casinoCard()
            } else if loadError==nil {ProgressView("Cargando ventas…")}
            Text("Auditoría Histórica de Pedidos (\(store.orders.count))").font(.title3.bold()).foregroundStyle(CasinoStyle.blue)
            TextField("Buscar comanda, cliente o plato…",text:$search).textFieldStyle(.roundedBorder)
            Picker("Estado",selection:$filter) {Text("Todos").tag("all");Text("Entregados").tag("delivered");Text("Cocina").tag("active");Text("Anulados").tag("cancelled")}.pickerStyle(.segmented)
            Text("Últimas 200 comandas. El período superior solo filtra las estadísticas.").font(.caption).foregroundStyle(.secondary)
            ForEach(history) {order in
                VStack(alignment:.leading,spacing:12) {
                    OrderRow(order:order)
                    NavigationLink {OrderDetailView(initial:order)} label:{Label("Auditoría y Detalle",systemImage:"receipt").frame(maxWidth:.infinity)}.casinoButton()
                }.casinoCard()
            }
        }
    }
    private func metric(_ title:String,_ value:String,_ color:Color)->some View {
        VStack(spacing:6) {Text(title).font(.caption).foregroundStyle(.secondary);Text(value).font(.headline).foregroundStyle(color)}.frame(maxWidth:.infinity).padding(10).background(CasinoStyle.background,in:RoundedRectangle(cornerRadius:12))
    }
    private func hide(_ p:Product) async {
        do {let _:APIMessage=try await store.api.request("/admin/products/\(p.id)",method:"PATCH",body:["active":false]);try await store.reload()} catch {store.report(error)}
        removing=nil
    }
    private func exportPDF() async {
        let selection=query
        downloading=true
        defer {downloading=false}
        do {
            let data=try await store.api.reportPDF("/admin/statistics.pdf"+selection)
            guard selection==query else {return}
            pdf=SalesDocument(data:data)
            exportName="Pronto-Casino-\(period)-\(statistics?.endDate ?? "")"
            exporting=true
        } catch {store.report(error)}
    }
    private func load() async {
        loadError=nil
        let selected=query
        do {let result:AdminStatistics=try await store.api.request("/admin/statistics"+selected);try Task.checkCancellation();if selected==query {statistics=result}}
        catch {if !Task.isCancelled {statistics=nil;loadError=error.localizedDescription}}
    }
}

struct AdminHistoryView: View {
    @EnvironmentObject var store:AppStore
    @State private var search=""
    @State private var filter="all"
    var filtered:[Order] {
        store.orders.filter {o in
            (filter=="all" || (filter=="active" ? o.isActive : o.status==filter)) &&
            (search.isEmpty || "\(o.displayCode) \(o.customerName) \(o.day)".localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        List {
            Section {
                Picker("Estado",selection:$filter) {
                    Text("Todos").tag("all");Text("Activos").tag("active")
                    Text("Listos").tag("ready");Text("Entregados").tag("delivered");Text("Anulados").tag("cancelled")
                }
            } footer:{Text("Hasta las 200 comandas más recientes. Las estadísticas incluyen todos los pedidos del período.")}
            if filtered.isEmpty {ContentUnavailableView("Sin resultados",systemImage:"magnifyingglass",description:Text("Prueba con otro nombre, número o estado."))}
            ForEach(filtered) {order in
                NavigationLink {OrderDetailView(initial:order)} label:{OrderRow(order:order)}
            }
        }.navigationTitle("Historial")
            .searchable(text:$search,prompt:"Comanda, cliente o fecha")
            .refreshable {await store.refresh()}
    }
}

private struct SalesDocument:FileDocument {
    static var readableContentTypes:[UTType] {[.pdf]}
    let data:Data
    init(data:Data) {self.data=data}
    init(configuration:ReadConfiguration) throws {
        guard let contents=configuration.file.regularFileContents else {throw CocoaError(.fileReadCorruptFile)}
        data=contents
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {FileWrapper(regularFileWithContents:data)}
}
