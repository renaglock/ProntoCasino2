import Foundation

/// Snapshot-based deduplication: SSE replay and manual refresh do not repeat alerts.
/// Persist only identifiers and seen states, never the customer's note.
struct OrderAlertTracker:Codable {
    struct Snapshot {
        let id:String
        let userId:String
        let status:String
        var isActive:Bool {["pending","confirmed","ready"].contains(status)}
    }
    enum Kind:String,Codable {case newOrder,ready}
    struct Change:Equatable {
        let orderId:String
        let kind:Kind
    }
    private(set) var initialized=false
    private var observed=Set<String>()
    private var readySeen=Set<String>()
    private var terminalSeen=Set<String>()

    mutating func consume(_ orders:[Snapshot],userId:String,isStaff:Bool)->[Change] {
        let visible=orders.filter {isStaff || $0.userId==userId}
        var changes:[Change]=[]
        for order in visible {
            if initialized && !terminalSeen.contains(order.id) {
                if isStaff && !observed.contains(order.id) && order.isActive {
                    changes.append(Change(orderId:order.id,kind:.newOrder))
                } else if !isStaff && order.status=="ready" && !readySeen.contains(order.id) {
                    changes.append(Change(orderId:order.id,kind:.ready))
                }
            }
            observed.insert(order.id)
            if order.status=="ready" {readySeen.insert(order.id)}
            if order.status=="delivered" || order.status=="cancelled" {terminalSeen.insert(order.id)}
        }
        initialized=true
        return changes
    }
}
