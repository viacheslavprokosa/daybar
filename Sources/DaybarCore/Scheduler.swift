import Foundation

public struct Scheduler {
    private let store: Storage
    public init(store: Storage) { self.store = store }
    public func tick(now: Date = Date(), repeatMinutes: Int) throws -> [PlannerEvent] {
        let due = try store.due(now:now,repeatMinutes:repeatMinutes)
        return try due.compactMap { try store.markAlert(id:$0.id,now:now) }
    }
}
@MainActor public final class WebhookService {
    private let store: Storage
    private let secrets: SecretStore
    private let session: URLSession
    private var running = false
    private var revision = 0
    public init(store: Storage,secrets: SecretStore,session:URLSession = secureSession()) { self.store = store; self.secrets = secrets; self.session = session }
    public func settingsChanged() throws { revision += 1; try store.cancelDeliveries() }
    public func flush() async {
        guard !running else { return }; running = true; defer { running = false }
        do {
            guard let secret = try secrets.get("webhook"), let destination = try store.setting("webhookURL"), !destination.isEmpty else { return }
            let expected = revision
            for delivery in try store.deliveries() {
                guard expected == revision else { return }
                guard delivery.url == destination, let url = URL(string:destination), url.scheme == "https" else {
                    try store.deliveryFailed(delivery.id,attempts:delivery.attempts,next:Date(),error:"Destination changed",dead:true); continue
                }
                let timestamp = String(Int(Date().timeIntervalSince1970))
                var request = URLRequest(url:url); request.httpMethod = "POST"; request.httpBody = delivery.payload; request.timeoutInterval = 10
                request.setValue("application/json",forHTTPHeaderField:"Content-Type")
                request.setValue(delivery.id,forHTTPHeaderField:"X-Daybar-Delivery")
                request.setValue(timestamp,forHTTPHeaderField:"X-Daybar-Timestamp")
                request.setValue(webhookSignature(secret:secret,timestamp:timestamp,payload:delivery.payload),forHTTPHeaderField:"X-Daybar-Signature")
                do {
                    let (_,response) = try await session.data(for:request)
                    guard (200...299).contains((response as? HTTPURLResponse)?.statusCode ?? 0) else { throw DaybarError("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)") }
                    guard expected == revision else { return }; try store.delivered(delivery.id)
                } catch {
                    guard expected == revision else { return }
                    let attempts = delivery.attempts+1
                    let delay = min(86400.0,30*pow(2,Double(max(0,attempts-1))))
                    try store.deliveryFailed(delivery.id,attempts:attempts,next:Date().addingTimeInterval(delay),error:error.localizedDescription,dead:attempts>=8)
                }
            }
        } catch { NSLog("Webhook worker: %@",error.localizedDescription) }
    }
}
