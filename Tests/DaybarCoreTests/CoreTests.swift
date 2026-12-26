import Foundation
import XCTest
@testable import DaybarCore

final class MemorySecrets: SecretStore {
    private var values: [String:String] = [:]
    func get(_ key: String) throws -> String? { values[key] }
    func set(_ key: String, _ value: String) throws { values[key] = value }
    func remove(_ key: String) throws { values[key] = nil }
}
final class CoreTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_271_200)
    func input(start: Date? = nil, allDay: Bool = false) -> EventInput {
        let start = start ?? now
        return EventInput(title:"Зустріч",description:"Опис",notes:"Примітка",startAt:start,endAt:start.addingTimeInterval(3600),allDay:allDay)
    }
    func testLocalCRUDAndNotes() throws {
        let store = try Storage(path:":memory:")
        let item = try store.saveLocal(input(),now:now)
        XCTAssertEqual(item.status,.pending)
        XCTAssertEqual(try store.get(item.id)?.title,"Зустріч")
        XCTAssertEqual(try store.list(DateInterval(start:now,end:now.addingTimeInterval(3600))).count,1)
        XCTAssertEqual(try store.saveNotes(id:item.id,notes:"Updated",now:now).notes,"Updated")
        var changed = input(); changed.title = "Оновлено"
        XCTAssertEqual(try store.saveLocal(changed,id:item.id,now:now).title,"Оновлено")
        try store.deleteLocal(id:item.id)
        XCTAssertNil(try store.get(item.id))
    }
    func testFireRepeatAndAcknowledgeAtomically() throws {
        let store = try Storage(path:":memory:")
        try store.set("webhookURL","https://example.com/webhook"); try store.set("webhookConfigured","true")
        let event = try store.saveLocal(input(),now:now)
        let scheduler = Scheduler(store:store)
        XCTAssertTrue(try scheduler.tick(now:now.addingTimeInterval(-1),repeatMinutes:3).isEmpty)
        XCTAssertEqual(try scheduler.tick(now:now,repeatMinutes:3).first?.status,.fired)
        XCTAssertTrue(try scheduler.tick(now:now.addingTimeInterval(120),repeatMinutes:3).isEmpty)
        XCTAssertEqual(try scheduler.tick(now:now.addingTimeInterval(180),repeatMinutes:3).count,1)
        _ = try store.acknowledge(id:event.id,now:now.addingTimeInterval(181))
        _ = try store.acknowledge(id:event.id,now:now.addingTimeInterval(182))
        XCTAssertTrue(try scheduler.tick(now:now.addingTimeInterval(480),repeatMinutes:3).isEmpty)
        XCTAssertTrue(try store.outstanding().isEmpty)
        let deliveries = try store.deliveries(now:now.addingTimeInterval(1000))
        let types = try deliveries.map { try Codec.decode(WebhookPayload.self,from:$0.payload).type }
        XCTAssertEqual(Set(types),Set([.created,.fired,.acknowledged]))
        XCTAssertEqual(types.count,3)
    }
    func testRescheduleResetsStatusAndAllDayNeverFires() throws {
        let store = try Storage(path:":memory:")
        let event = try store.saveLocal(input(),now:now)
        _ = try store.markAlert(id:event.id,now:now)
        _ = try store.acknowledge(id:event.id,now:now)
        let later = try store.saveLocal(input(start:now.addingTimeInterval(7200)),id:event.id,now:now)
        XCTAssertEqual(later.status,.pending)
        _ = try store.saveLocal(input(allDay:true),now:now)
        XCTAssertTrue(try Scheduler(store:store).tick(now:now,repeatMinutes:3).isEmpty)
    }
    func testRestartPersistsDataAndOutbox() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let path = folder.appendingPathComponent("test.sqlite").path
        var store: Storage? = try Storage(path:path)
        try store?.set("webhookURL","https://example.com/webhook"); try store?.set("webhookConfigured","true")
        let event = try XCTUnwrap(store?.saveLocal(input(),now:now))
        _ = try store?.markAlert(id:event.id,now:now)
        _ = try store?.acknowledge(id:event.id,now:now)
        store = nil
        let restored = try Storage(path:path)
        XCTAssertEqual(try restored.get(event.id)?.status,.acknowledged)
        XCTAssertEqual(try restored.deliveries(now:now).count, 3)
    }
    func testAuthenticationAndHMAC() throws {
        XCTAssertTrue(validBearer("Bearer hello",token:"hello"))
        XCTAssertFalse(validBearer("Bearer wrong",token:"hello"))
        XCTAssertFalse(validBearer(nil,token:"hello"))
        XCTAssertFalse(constantTimeEqual("ab","ac"))
        let signature = webhookSignature(secret:"secret",timestamp:"123",payload:Data("{}".utf8))
        XCTAssertEqual(signature,"sha256=4468c5e304ca107335ae2982d764fdf304214175c7dc3ad06921848d275abb92")
    }
    func testDayBoundaryAndValidation() throws {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"Europe/Berlin")!
        let start = calendar.date(from:DateComponents(year:2026,month:3,day:29,hour:12))!
        XCTAssertEqual(dayRange(start,calendar:calendar).duration,23*3600)
        var invalid = input(); invalid.title = " "
        XCTAssertThrowsError(try invalid.validated())
        invalid = input(); invalid.endAt = invalid.startAt
        XCTAssertThrowsError(try invalid.validated())
    }
    func testFieldValidationAndCorrectedRetry() throws {
        let store = try Storage(path:":memory:")
        var value = input()
        value.title = " "
        value.endAt = value.startAt
        XCTAssertEqual(value.validationIssues,[.titleRequired,.invalidDateRange])
        XCTAssertThrowsError(try store.saveLocal(value,now:now))
        XCTAssertTrue(try store.list(dayRange(now)).isEmpty)
        value.title = "  Виправлено  "
        value.endAt = value.startAt.addingTimeInterval(300)
        XCTAssertTrue(value.validationIssues.isEmpty)
        let saved = try store.saveLocal(value,now:now)
        XCTAssertEqual(saved.title,"Виправлено")
        XCTAssertEqual(try store.list(dayRange(now)).count,1)
    }
    func testAllDayEditorDatesAreInclusive() throws {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"Europe/Berlin")!
        let start = calendar.date(from:DateComponents(year:2026,month:3,day:29,hour:12))!
        let editor = EventInput(title:"День",startAt:start,endAt:start,allDay:true)
        let value = try editor.fromEditor(calendar:calendar).validated()
        XCTAssertEqual(value.endAt.timeIntervalSince(value.startAt),23*3600)
        let event = PlannerEvent(id:"1",source:.local,title:value.title,startAt:value.startAt,endAt:value.endAt,allDay:true)
        XCTAssertEqual(EventInput.forEditor(event:event,calendar:calendar).fromEditor(calendar:calendar),value)
        var invalid = editor
        invalid.endAt = calendar.date(byAdding:.day,value:-1,to:start)!
        XCTAssertEqual(invalid.fromEditor(calendar:calendar).validationIssues,[.invalidDateRange])
    }
    func testSchedulerPastLimitAndCurrentEvent() throws {
        let store = try Storage(path:":memory:")
        let old = try store.saveLocal(input(start:now.addingTimeInterval(-4*86400)),now:now)
        let current = try store.saveLocal(input(),now:now)
        let due = try Scheduler(store:store).tick(now:now,repeatMinutes:3)
        XCTAssertEqual(due.map(\.id),[current.id])
        XCTAssertEqual(try store.get(old.id)?.status,.pending)
    }
    func testReleaseCatalogOnlyAcceptsNewVerifiedRepoAssets() throws {
        let correct = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        func release(_ tag: String, host: String = "github.com", digest: String? = nil, draft: Bool = false) -> [String:Any] {
            ["tag_name":tag,"draft":draft,"prerelease":true,"assets":[["name":"Daybar-macos-arm64.dmg","size":3,"digest":digest ?? correct,"browser_download_url":"https://\(host)/viacheslavprokosa/daybar/releases/download/\(tag)/Daybar-macos-arm64.dmg"]]]
        }
        let fixtures = [release("v0.2.9"),release("v0.2.10"),release("v0.1.0"),release("v0.3.0",draft:true),release("v0.4.0",host:"example.org"),release("v0.5.0",digest:"sha256:bad")]
        let data = try JSONSerialization.data(withJSONObject:fixtures)
        let update = try XCTUnwrap(UpdateCatalog.latest(in:data,current:"0.2.1"))
        XCTAssertEqual(update.version,"0.2.10")
        XCTAssertTrue(UpdateCatalog.verify(Data("abc".utf8),update:update))
        XCTAssertFalse(UpdateCatalog.verify(Data("abd".utf8),update:update))
        XCTAssertNil(try UpdateCatalog.latest(in:data,current:"0.2.10"))
        XCTAssertTrue(UpdateCatalog.isARM64Executable(Data([0xcf,0xfa,0xed,0xfe,0x0c,0x00,0x00,0x01])))
        XCTAssertFalse(UpdateCatalog.isARM64Executable(Data([0xcf,0xfa,0xed,0xfe,0x07,0x00,0x00,0x01])))
    }
    @MainActor func testReadAPIWithBearer() async throws {
        let store = try Storage(path:":memory:"), secrets = MemorySecrets()
        let current = Calendar.current.startOfDay(for:Date()).addingTimeInterval(9*3600)
        _ = try store.saveLocal(input(start:current))
        let api = ReadAPI(store:store,secrets:secrets)
        try await api.configure(enabled:true)
        defer { api.stop() }
        let token = try api.getToken()
        let url = URL(string:"http://127.0.0.1:17379/events/today")!
        let (_, unauthenticated) = try await URLSession.shared.data(from:url)
        XCTAssertEqual((unauthenticated as? HTTPURLResponse)?.statusCode,401)
        var request = URLRequest(url:url); request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        let (data,response) = try await URLSession.shared.data(for:request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode,200)
        let decoded = try JSONSerialization.jsonObject(with:data) as? [String:Any]
        XCTAssertEqual((decoded?["events"] as? [[String:Any]])?.count,1)
    }
}
