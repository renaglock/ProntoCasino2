import SwiftUI
import AVFoundation
import CryptoKit

struct InAppOrderNotice:Identifiable {
    let orderId:String
    let comanda:String
    let kind:OrderAlertTracker.Kind
    var id:String {kind.rawValue+":"+orderId}
    var title:String {kind == .newOrder ? "Nueva comanda #\(comanda)" : "¡Tu comanda #\(comanda) está lista!"}
    var message:String {kind == .newOrder ? "Revisa el pedido y las indicaciones del cliente." : "Acércate a caja y muestra tu QR para retirar."}
    var icon:String {kind == .newOrder ? "bell.badge.fill" : "checkmark.seal.fill"}
}

@MainActor
final class OrderAlertSound {
    private var player:AVAudioPlayer?
    private var deactivate:Task<Void,Never>?
    private var lastPlayed=Date.distantPast
    func play() {
        guard Date().timeIntervalSince(lastPlayed)>1.5,let asset=NSDataAsset(name:"OrderChime") else {return}
        lastPlayed=Date();deactivate?.cancel()
        do {
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.ambient,mode:.default)
            try session.setActive(true)
            player=try AVAudioPlayer(data:asset.data)
            player?.volume=0.8
            player?.play()
            deactivate=Task {
                do {try await Task.sleep(for:.seconds(1.2))} catch {return}
                try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            }
        } catch { /* The visible notice always remains available. */ }
    }
}

func orderAlertStorageKey(server:String,user:User)->String {
    let digest=SHA256.hash(data:Data("\(server)|\(user.id)|\(user.role)".utf8))
    return "orderAlerts.v1."+digest.map {String(format:"%02x",$0)}.joined()
}

struct OrderNoticeBanner:View {
    @EnvironmentObject var store:AppStore
    let notice:InAppOrderNotice
    let open:()->Void
    var body:some View {
        HStack(alignment:.top,spacing:12) {
            Button(action:open) {
                HStack(alignment:.top,spacing:12) {
                    Image(systemName:notice.icon).font(.title2)
                    VStack(alignment:.leading,spacing:4) {
                        Text(notice.title).font(.headline)
                        Text(notice.message).font(.subheadline)
                        Text("Ver comanda").font(.caption.bold())
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }.buttonStyle(.plain).accessibilityIdentifier("order.notice")
            Button {store.dismissNotice(notice.id)} label:{Image(systemName:"xmark.circle.fill").font(.title2).padding(4)}
                .buttonStyle(.plain).accessibilityLabel("Cerrar aviso")
        }.padding(14).foregroundStyle(.white)
            .background(CasinoStyle.navy,in:RoundedRectangle(cornerRadius:18))
            .padding(.horizontal,12).padding(.vertical,6)
    }
}

struct ReadyOrdersNotice:View {
    @EnvironmentObject var store:AppStore
    private var ready:[Order] {store.orders.filter {$0.userId==store.user?.id && $0.status=="ready"}}
    var body:some View {
        if store.user?.isStaff != true {
            ForEach(ready) {order in
                NavigationLink {OrderDetailView(initial:order)} label:{
                    VStack(alignment:.leading,spacing:8) {
                        Label("¡Comanda #\(order.displayCode) lista para retirar!",systemImage:"checkmark.seal.fill").font(.headline)
                        Text("Muestra tu QR en caja. Toca para ver la comanda.").font(.subheadline)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
                        .foregroundStyle(.white).background(CasinoStyle.navy,in:RoundedRectangle(cornerRadius:20))
                }.buttonStyle(.plain).accessibilityIdentifier("order.ready.\(order.id)")
            }
        }
    }
}

struct OrderNoteView:View {
    let text:String
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Label("INDICACIONES DEL CLIENTE",systemImage:"exclamationmark.bubble.fill")
                .font(.caption.bold()).foregroundStyle(Color.primary)
            Text(text).font(.body.weight(.semibold)).foregroundStyle(.primary)
                .fixedSize(horizontal:false,vertical:true)
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.orange.opacity(0.18),in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(Color.orange,lineWidth:2))
            .accessibilityElement(children:.combine).accessibilityIdentifier("order.note")
    }
}

struct OrderSoundSettings:View {
    @EnvironmentObject var store:AppStore
    var body:some View {
        DisclosureGroup("Avisos de comandas") {
            VStack(alignment:.leading,spacing:10) {
                Toggle("Sonido de avisos",isOn:$store.soundEnabled)
                Button("Probar sonido") {store.testSound()}
                Text("Avisos con la app abierta y conectada. El sonido respeta el modo silencio.").font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical,8)
        }.font(.subheadline)
    }
}
