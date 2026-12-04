import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published var user: User?
    @Published var products: [Product] = []
    @Published var orders: [Order] = []
    @Published var cart: [String: Int] = [:]
    @Published var cartNote="" {didSet {if cartNote != oldValue {checkoutKey=UUID().uuidString}}}
    @Published var notices:[InAppOrderNotice]=[]
    @Published var soundEnabled=UserDefaults.standard.object(forKey:"orderSoundEnabled") as? Bool ?? true {
        didSet {UserDefaults.standard.set(soundEnabled,forKey:"orderSoundEnabled")}
    }
    var appActive=false
    private var alertScope=""
    private var tracker=OrderAlertTracker()
    private let alertSound=OrderAlertSound()
    private var reloadRevision=0
    @Published var error: String?
    @Published var busy = false
    @Published var restoring = true
    @Published var connected = false
    @Published var server: String
    @Published var lastCreated: Order?
    @Published var wallet:DemoWallet?
    let api: APIClient
    private var checkoutSelection=""
    private var checkoutKey = UUID().uuidString
    private var deliveryKeys: [String: String] = [:]
    private var cursor = 0

    init() {
        let server = UserDefaults.standard.string(forKey: "apiURL") ?? "https://localhost:8443"
        self.server = server
        api = APIClient(baseURL: URL(string: server) ?? URL(string: "https://localhost:8443")!)
    }
    var cartCount: Int { cart.values.reduce(0,+) }
    var total: Int { products.reduce(0) { $0 + $1.sellingPrice * (cart[$1.id] ?? 0) } }
    var categories: [String] { Array(Set(products.filter(\.active).map(\.category))).sorted() }

    func report(_ caught: Error) {
        if caught is CancellationError || (caught as NSError).code == NSURLErrorCancelled { return }
        if (caught as? APIError)?.status == 401 {
            api.clearSession(); wallet=nil; user = nil; cart = [:]; cartNote=""; notices=[]; orders = []; connected = false
        }
        error = caught.localizedDescription
    }
    func configure(_ text: String) throws {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: normalized), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty else { throw APIError(status:0,message:"Usa una URL HTTPS sin ruta, por ejemplo https://localhost:8443") }
        if normalized != server {
            api.clearSession()
            user=nil;wallet=nil;cart=[:];cartNote="";notices=[];orders=[];products=[];lastCreated=nil;connected=false;error=nil
            checkoutKey=UUID().uuidString;checkoutSelection="";deliveryKeys=[:]
            api.baseURL = url
            server = normalized
            UserDefaults.standard.set(normalized, forKey:"apiURL")
            cursor = 0
        }
    }
    func restore() async {
        defer { restoring = false }
        guard api.credentials != nil else { return }
        do { user = try await api.request("/me"); try await reload() }
        catch { report(error) }
    }
    func login(email: String, password: String, address: String) async {
        busy = true
        defer { busy = false }
        do {
            try configure(address)
            let result: LoginResponse = try await api.request("/auth/login",method:"POST",body:["email":email,"password":password],retry:false)
            try startSession(result)
            try await reload()
        } catch { report(error) }
    }
    private func startSession(_ result: LoginResponse) throws {
        let credentials = Credentials(accessToken: result.accessToken, refreshToken: result.refreshToken)
        try Keychain.save(credentials, server: server)
        api.credentials = credentials
        cursor = 0
        user = result.user
    }

    func register(name: String, email: String, password: String, address: String) async throws {
        busy = true
        defer { busy = false }
        try configure(address)
        let result: LoginResponse = try await api.request(
            "/auth/register", method: "POST",
            body: ["name": name, "email": email, "password": password], retry: false
        )
        try startSession(result)
        await refresh()
    }

    func guest(address:String) async {
        busy=true
        defer {busy=false}
        do {
            try configure(address)
            let result:LoginResponse=try await api.request("/auth/guest",method:"POST",retry:false)
            try startSession(result)
            try await reload()
        } catch {report(error)}
    }
    func emptyCart() {guard !busy else {return};cart=[:];cartNote="";notices=[];checkoutKey=UUID().uuidString}
    func logout() async {
        busy = true
        defer { busy = false }
        do {
            let _: APIMessage = try await api.request("/auth/logout",method:"POST")
            api.clearSession(); wallet=nil; user=nil; cart=[:];cartNote="";notices=[]; products=[]; orders=[]; cursor=0; connected=false
        } catch { report(error) }
    }
    func reload() async throws {
        guard let currentUser = user else { return }
        reloadRevision += 1
        let revision=reloadRevision, currentServer=server
        let suffix = currentUser.role == "admin" ? "?include_inactive=true" : ""
        let freshProducts: [Product] = try await api.request("/products"+suffix)
        let path = currentUser.isStaff ? "/cashier/orders?active=false" : "/orders"
        let freshOrders: [Order] = try await api.request(path)
        let freshWallet:DemoWallet? = currentUser.isStaff ? nil : try await api.request("/wallet")
        try Task.checkCancellation()
        guard user?.id == currentUser.id, server==currentServer, revision==reloadRevision else { return }
        products = freshProducts
        orders = freshOrders
        wallet = freshWallet
        receiveAlerts(freshOrders,user:currentUser)
    }
    func refresh() async { do { try await reload() } catch { report(error) } }
    func setQuantity(_ p: Product, _ quantity: Int) {
        guard !busy else { return }
        let newValue = min(max(quantity,0),min(p.stock,50))
        if newValue == 0 { cart.removeValue(forKey:p.id) } else { cart[p.id]=newValue }
        checkoutKey = UUID().uuidString
    }
    func checkout(paymentMethod:String,cardId:String?) async throws -> Order {
        guard !cart.isEmpty && !busy else {throw APIError(status:0,message:"El carrito está vacío o hay una operación en curso.")}
        busy=true
        defer {busy=false}
        let selection=paymentMethod+":"+(cardId ?? "")
        if checkoutSelection != selection {checkoutKey=UUID().uuidString;checkoutSelection=selection}
        let items:[[String:Any]]=cart.sorted {$0.key<$1.key}.map {["product_id":$0.key,"quantity":$0.value]}
        var body:[String:Any]=["items":items,"payment_method":paymentMethod,"note":cartNote.trimmingCharacters(in:.whitespacesAndNewlines)]
        if let cardId {body["card_id"]=cardId}
        let created:Order=try await api.request("/orders",method:"POST",body:body,key:checkoutKey)
        cart=[:];cartNote="";notices=[];checkoutKey=UUID().uuidString;lastCreated=created
        remember(created)
        try? await reload()
        return created
    }
    func addDemoCard(name:String,key:String) async throws {
        guard !busy else {throw APIError(status:0,message:"Espera a que termine la operación actual.")}
        busy=true;defer {busy=false}
        let update:WalletUpdate=try await api.request("/wallet/cards",method:"POST",body:["name":name],key:key)
        wallet=update.wallet
    }
    func removeDemoCard(_ card:DemoCard) async throws {
        guard !busy else {throw APIError(status:0,message:"Espera a que termine la operación actual.")}
        busy=true;defer {busy=false}
        let update:WalletUpdate=try await api.request("/wallet/cards/\(card.id)",method:"DELETE")
        wallet=update.wallet
    }
    func topUp(cardId:String,amount:Int,key:String) async throws {
        guard !busy else {throw APIError(status:0,message:"Espera a que termine la operación actual.")}
        busy=true;defer {busy=false}
        let update:WalletUpdate=try await api.request("/wallet/top-ups",method:"POST",body:["card_id":cardId,"amount":amount],key:key)
        wallet=update.wallet
    }
    func status(_ order: Order, to status: String) async {
        guard !busy else { return }; busy=true
        defer { busy=false }
        do {
            let _: Order = try await api.request("/cashier/orders/\(order.id)/status",method:"PATCH",body:["status":status])
            try await reload()
        } catch { report(error) }
    }
    func remember(_ order:Order) {
        if let index=orders.firstIndex(where:{$0.id==order.id}) {orders[index]=order}
        else {orders.insert(order,at:0)}
    }
    func deliver(_ order: Order, verification:PickupVerification) async -> Order? {
        guard !busy else {return nil};busy=true
        defer {busy=false}
        let token=verification.verificationToken
        let key=deliveryKeys[token] ?? UUID().uuidString
        deliveryKeys[token]=key
        do {
            let updated:Order=try await api.request("/cashier/orders/\(order.id)/deliver",method:"POST",body:["verification_token":token],key:key)
            remember(updated)
            await refresh()
            return updated
        } catch {report(error);return nil}
    }
    func cancel(_ order:Order,reason:String,key:String) async -> Order? {
        guard !busy else {return nil};busy=true
        defer {busy=false}
        do {
            let updated:Order=try await api.request("/cashier/orders/\(order.id)/cancel",method:"POST",body:["reason":reason],key:key)
            remember(updated)
            await refresh()
            return updated
        } catch {report(error);return nil}
    }
    func dismissNotice(_ id:String) {notices.removeAll {$0.id==id}}
    func testSound() {alertSound.play()}
    private func receiveAlerts(_ fresh:[Order],user:User) {
        guard appActive else {return}
        let scope=orderAlertStorageKey(server:server,user:user)
        if scope != alertScope {
            alertScope=scope;notices=[]
            tracker=UserDefaults.standard.data(forKey:scope).flatMap {try? JSONDecoder().decode(OrderAlertTracker.self,from:$0)} ?? OrderAlertTracker()
        }
        let changes=tracker.consume(fresh.map {.init(id:$0.id,userId:$0.userId,status:$0.status)},userId:user.id,isStaff:user.isStaff)
        if let data=try? JSONEncoder().encode(tracker) {UserDefaults.standard.set(data,forKey:scope)}
        notices.removeAll {notice in !fresh.contains {$0.id==notice.orderId && (notice.kind == .ready ? $0.status=="ready" : $0.isActive)}}
        for change in changes {
            if let order=fresh.first(where:{$0.id==change.orderId}) {
                let notice=InAppOrderNotice(orderId:order.id,comanda:order.displayCode,kind:change.kind)
                if !notices.contains(where:{$0.id==notice.id}) {notices.append(notice)}
            }
        }
        notices=Array(notices.suffix(20))
        if !changes.isEmpty && soundEnabled {alertSound.play()}
    }
    func live() async {
        while !Task.isCancelled && user != nil {
            do {
                try await reload()
                let bytes = try await api.events(after:cursor)
                connected=true
                var pendingCursor = cursor
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    if line.hasPrefix("id: ") { pendingCursor=Int(line.dropFirst(4)) ?? cursor }
                    if line.hasPrefix("data: ") { try await reload(); cursor=pendingCursor }
                }
                connected=false
            } catch {
                connected=false
                if Task.isCancelled { return }
                if (error as? APIError)?.status == 401 { report(error); return }
            }
            try? await Task.sleep(for:.seconds(3))
        }
        connected=false
    }
}
