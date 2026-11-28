import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published var user: User?
    @Published var products: [Product] = []
    @Published var orders: [Order] = []
    @Published var cart: [String: Int] = [:]
    @Published var error: String?
    @Published var busy = false
    @Published var restoring = true
    @Published var connected = false
    @Published var server: String
    @Published var lastCreated: Order?
    let api: APIClient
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
            api.clearSession(); user = nil; cart = [:]; orders = []; connected = false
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
            let credentials = Credentials(accessToken:result.accessToken,refreshToken:result.refreshToken)
            try Keychain.save(credentials,server:server)
            api.credentials = credentials
            cursor = 0
            user = result.user
            try await reload()
        } catch { report(error) }
    }
    func guest(address:String) async {
        busy=true
        defer {busy=false}
        do {
            try configure(address)
            let result:LoginResponse=try await api.request("/auth/guest",method:"POST",retry:false)
            let credentials=Credentials(accessToken:result.accessToken,refreshToken:result.refreshToken)
            try Keychain.save(credentials,server:server)
            api.credentials=credentials;user=result.user;cursor=0
            try await reload()
        } catch {report(error)}
    }
    func emptyCart() {guard !busy else {return};cart=[:];checkoutKey=UUID().uuidString}
    func logout() async {
        busy = true
        defer { busy = false }
        do {
            let _: APIMessage = try await api.request("/auth/logout",method:"POST")
            api.clearSession(); user=nil; cart=[:]; products=[]; orders=[]; cursor=0; connected=false
        } catch { report(error) }
    }
    func reload() async throws {
        guard let currentUser = user else { return }
        let suffix = currentUser.role == "admin" ? "?include_inactive=true" : ""
        let freshProducts: [Product] = try await api.request("/products"+suffix)
        let path = currentUser.isStaff ? "/cashier/orders?active=false" : "/orders"
        let freshOrders: [Order] = try await api.request(path)
        try Task.checkCancellation()
        guard user?.id == currentUser.id else { return }
        products = freshProducts
        orders = freshOrders
    }
    func refresh() async { do { try await reload() } catch { report(error) } }
    func setQuantity(_ p: Product, _ quantity: Int) {
        guard !busy else { return }
        let newValue = min(max(quantity,0),min(p.stock,50))
        if newValue == 0 { cart.removeValue(forKey:p.id) } else { cart[p.id]=newValue }
        checkoutKey = UUID().uuidString
    }
    func checkout() async -> Bool {
        guard !cart.isEmpty && !busy else { return false }
        busy=true
        defer { busy=false }
        let items: [[String:Any]] = cart.sorted { $0.key < $1.key }.map { ["product_id":$0.key,"quantity":$0.value] }
        do {
            let created: Order = try await api.request("/orders",method:"POST",body:["items":items,"payment_method":"simulated"],key:checkoutKey)
            cart=[:]; checkoutKey=UUID().uuidString; lastCreated=created
            orders.insert(created,at:0)
            await refresh()
            return true
        } catch { report(error); return false }
    }
    func status(_ order: Order, to status: String) async {
        guard !busy else { return }; busy=true
        defer { busy=false }
        do {
            let _: Order = try await api.request("/cashier/orders/\(order.id)/status",method:"PATCH",body:["status":status])
            try await reload()
        } catch { report(error) }
    }
    func deliver(_ order: Order) async {
        guard !busy else { return }; busy=true
        defer { busy=false }
        let key = deliveryKeys[order.id] ?? UUID().uuidString
        deliveryKeys[order.id] = key
        do {
            let _: Order = try await api.request("/cashier/orders/\(order.id)/deliver",method:"POST",key:key)
            try await reload()
        } catch { report(error) }
    }
    func live() async {
        while !Task.isCancelled && user != nil {
            do {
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
