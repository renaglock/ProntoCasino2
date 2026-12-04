import Foundation

func snapshot(_ id:String,_ status:String,_ user:String="student")->OrderAlertTracker.Snapshot {
    .init(id:id,userId:user,status:status)
}
var cashier=OrderAlertTracker()
assert(cashier.consume([snapshot("old","pending")],userId:"cashier",isStaff:true).isEmpty)
let first=cashier.consume([snapshot("old","pending"),snapshot("new","pending")],userId:"cashier",isStaff:true)
assert(first == [.init(orderId:"new",kind:.newOrder)])
assert(cashier.consume([snapshot("new","confirmed")],userId:"cashier",isStaff:true).isEmpty)
var restored=try JSONDecoder().decode(OrderAlertTracker.self,from:JSONEncoder().encode(cashier))
assert(restored.consume([snapshot("new","ready")],userId:"cashier",isStaff:true).isEmpty)
assert(restored.consume([snapshot("finished","delivered")],userId:"cashier",isStaff:true).isEmpty)
assert(restored.consume([snapshot("finished","pending")],userId:"cashier",isStaff:true).isEmpty)
var student=OrderAlertTracker()
assert(student.consume([snapshot("existing","ready"),snapshot("mine","pending")],userId:"student",isStaff:false).isEmpty)
assert(student.consume([snapshot("existing","ready"),snapshot("mine","ready"),snapshot("foreign","ready","other")],userId:"student",isStaff:false) == [.init(orderId:"mine",kind:.ready)])
assert(student.consume([snapshot("mine","ready")],userId:"student",isStaff:false).isEmpty)
assert(student.consume([snapshot("mine","delivered")],userId:"student",isStaff:false).isEmpty)
assert(student.consume([snapshot("mine","ready")],userId:"student",isStaff:false).isEmpty)
print("Order alert checks passed: baseline, new order, ready, replay, restore, ownership and terminal states.")
