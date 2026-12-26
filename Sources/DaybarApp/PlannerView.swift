import AppKit
import DaybarCore
import SwiftUI

private struct EditorContext: Identifiable {
    let id = UUID()
    let event: PlannerEvent?
    let input: EventInput
}
private func dateLabel(_ date: Date) -> String {
    let formatter = DateFormatter(); formatter.locale = Locale(identifier: "uk_UA")
    formatter.dateFormat = "EEEE, d MMMM yyyy"
    return formatter.string(from: date).capitalized
}
private func timeLabel(_ date: Date) -> String { date.formatted(.dateTime.hour().minute()) }
private func eventTime(_ event: PlannerEvent) -> String { event.allDay ? "Увесь день" : "\(timeLabel(event.startAt)) – \(timeLabel(event.endAt))" }
private func statusLabel(_ status: EventStatus) -> String {
    switch status { case .pending: return "Заплановано"; case .fired: return "Очікує підтвердження"; case .acknowledged: return "Побачив" }
}
private func statusColor(_ event: PlannerEvent) -> Color {
    switch event.status { case .pending: return .accentColor; case .fired: return .orange; case .acknowledged: return .green }
}

@MainActor
struct PlannerView: View {
    @ObservedObject var model: PlannerModel
    @State private var editor: EditorContext?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch model.page {
                case .calendar: calendar
                case .reminders: ReminderList(model: model, openEvent: { event in model.select(event); model.page = .calendar })
                    .padding(24)
                case .settings: SettingsPage(model: model).padding(24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 900, minHeight: 580)
        .sheet(item: $editor) { context in EventEditor(model: model, context: context) }
        .alert("Daybar", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 28, weight: .semibold)).foregroundColor(.accentColor)
                Text("Daybar").font(.system(size: 23, weight: .bold))
            }
            .padding(.horizontal, 12).padding(.bottom, 22)
            ForEach(PlannerPage.allCases, id: \.self) { item in
                Button {
                    model.page = item
                    if item == .settings { model.notificationManager?.refreshPermission() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).frame(width: 19)
                        Text(item.rawValue)
                        Spacer(minLength: 0)
                        if item == .reminders && !model.outstanding.isEmpty {
                            Text(String(model.outstanding.count)).font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.17), in: Capsule())
                        }
                    }
                    .padding(.vertical, 10).padding(.horizontal, 11)
                    .foregroundColor(model.page == item ? .accentColor : .primary)
                    .background(model.page == item ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Spacer()
            Label("Локальний календар", systemImage: "internaldrive")
                .font(.caption.weight(.semibold))
            Text("Ваші події зберігаються на цьому Mac.").font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).padding(.top, 25).frame(width: 202)
        .background(.regularMaterial)
    }
    private var calendar: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(Calendar.current.isDateInToday(model.day) ? "Сьогодні" : "Календар").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                    Text(dateLabel(model.day)).font(.title2.bold()).lineLimit(1)
                }
                Spacer()
                HStack(spacing: 4) {
                    Button { model.stepDay(-1) } label: { Image(systemName: "chevron.left") }
                    Button("Сьогодні") { model.selectDay(Date()) }
                    Button { model.stepDay(1) } label: { Image(systemName: "chevron.right") }
                }
                DatePicker("", selection: Binding(get: { model.day }, set: { model.selectDay($0) }), displayedComponents: .date)
                    .labelsHidden().frame(width: 116)
                Button { openEditor(nil) } label: { Label("Подія", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            Divider()
            weekStrip
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Подій: \(model.events.count)").font(.caption.weight(.medium))
                        Spacer()
                        Text(TimeZone.current.identifier).font(.caption)
                    }.foregroundColor(.secondary).padding(.horizontal, 14).padding(.vertical, 9)
                    Divider()
                    allDayRow
                    Divider()
                    DayGrid(events: model.events.filter { !$0.allDay }, date: model.day, selectedID: model.selectedID, select: { model.selectedID = $0.id })
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                if let event = model.selected {
                    EventDetail(model: model, event: event, edit: { openEditor(event) }).id(event.id)
                        .frame(width: 290)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "calendar").font(.system(size: 39)).foregroundColor(.secondary)
                        Text("Оберіть подію").font(.headline)
                        Text("Деталі й примітки з'являться тут.").font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxHeight: .infinity).padding(20).frame(width: 290)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
    private var weekStrip: some View {
        let calendar = Calendar.current
        let first = calendar.dateInterval(of: .weekOfYear, for: model.day)?.start ?? model.day
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { offset in
                if let date = calendar.date(byAdding: .day, value: offset, to: first) {
                    let chosen = calendar.isDate(date, inSameDayAs: model.day)
                    Button { model.selectDay(date) } label: {
                        VStack(spacing: 4) {
                            Text(date.formatted(.dateTime.weekday(.short).locale(Locale(identifier: "uk_UA"))))
                                .font(.caption).foregroundColor(chosen ? .accentColor : .secondary)
                            Text(String(calendar.component(.day, from: date))).font(.system(size: 17, weight: .semibold))
                        }.frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundColor(chosen ? .accentColor : .primary)
                            .background(chosen ? Color.accentColor.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
        }.padding(.horizontal, 22).padding(.vertical, 8)
    }
    private var allDayRow: some View {
        HStack(spacing: 8) {
            Text("Увесь день").font(.caption).foregroundColor(.secondary).frame(width: 70, alignment: .leading)
            if model.events.filter(\.allDay).isEmpty { Text("—").foregroundColor(.secondary) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.events.filter(\.allDay)) { event in
                        Button(event.title) { model.selectedID = event.id }
                            .buttonStyle(.bordered)
                            .tint(model.selectedID == event.id ? .accentColor : .secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 14).padding(.vertical, 8)
    }
    private func openEditor(_ event: PlannerEvent?) {
        if let event { editor = EditorContext(event: event, input: EventInput.forEditor(event: event)); return }
        let calendar = Calendar.current
        let start = calendar.isDateInToday(model.day)
            ? Date(timeIntervalSince1970: (floor(Date().timeIntervalSince1970 / 300) + 1) * 300)
            : calendar.date(bySettingHour: 9, minute: 0, second: 0, of: model.day) ?? model.day
        editor = EditorContext(event: nil, input: EventInput(startAt: start, endAt: start.addingTimeInterval(3600)))
    }
}

private struct PlacedEvent: Identifiable {
    var event: PlannerEvent
    var start: Double
    var end: Double
    var lane: Int = 0
    var lanes: Int = 1
    var id: String { event.id }
}
private func placeEvents(_ events: [PlannerEvent], date: Date) -> [PlacedEvent] {
    let range = dayRange(date)
    func minutes(_ value: Date) -> Double {
        if value <= range.start { return 0 }
        if value >= range.end { return 1440 }
        let c = Calendar.current.dateComponents([.hour,.minute,.second],from:value)
        return Double((c.hour ?? 0)*60 + (c.minute ?? 0)) + Double(c.second ?? 0)/60
    }
    let ordered = events.map { event in
        let start = minutes(event.startAt)
        return PlacedEvent(event: event, start: start, end: min(1440,max(start+12,minutes(event.endAt))))
    }.sorted { $0.start < $1.start }
    var result: [PlacedEvent] = [], group: [PlacedEvent] = [], laneEnds: [Double] = [], groupEnd = 0.0
    func finish() {
        for var item in group { item.lanes = max(1,laneEnds.count); result.append(item) }
        group.removeAll(); laneEnds.removeAll(); groupEnd = 0
    }
    for var item in ordered {
        if !group.isEmpty && item.start >= groupEnd { finish() }
        if let lane = laneEnds.firstIndex(where: { $0 <= item.start }) { item.lane = lane; laneEnds[lane] = item.end }
        else { item.lane = laneEnds.count; laneEnds.append(item.end) }
        groupEnd = max(groupEnd,item.end); group.append(item)
    }
    if !group.isEmpty { finish() }
    return result
}
@MainActor
private struct DayGrid: View {
    let events: [PlannerEvent]
    let date: Date
    let selectedID: String?
    let select: (PlannerEvent) -> Void
    let hourHeight: CGFloat = 66
    private var hourToShow: Int { Calendar.current.isDateInToday(date) ? max(0,Calendar.current.component(.hour,from:Date())-2) : 7 }
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            VStack(spacing: 0) {
                                HStack(alignment: .top, spacing: 0) {
                                    Text(String(format: "%02d:00",hour))
                                        .font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                                        .frame(width: 58, alignment: .trailing).padding(.trailing, 9).padding(.top, 4)
                                    VStack(spacing: 0) {
                                        Rectangle().fill(Color.secondary.opacity(0.16)).frame(height: 1)
                                        Spacer()
                                        Rectangle().fill(Color.secondary.opacity(0.07)).frame(height: 1)
                                        Spacer()
                                    }
                                }
                            }.frame(height: hourHeight).id(hour)
                        }
                    }
                    GeometryReader { proxy in
                        let left: CGFloat = 70
                        let width = max(1,proxy.size.width-left-9)
                        ForEach(placeEvents(events,date:date)) { item in
                            let laneWidth = width/CGFloat(item.lanes)
                            Button { select(item.event) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.event.title).font(.system(size: 12,weight:.semibold)).lineLimit(1)
                                    Text(eventTime(item.event)).font(.system(size: 10)).lineLimit(1).opacity(0.8)
                                    Spacer(minLength: 0)
                                }.padding(7).frame(maxWidth: .infinity,maxHeight: .infinity,alignment:.topLeading)
                                    .background(statusColor(item.event).opacity(item.event.status == .acknowledged ? 0.11 : 0.17))
                                    .overlay(alignment: .leading) { Rectangle().fill(statusColor(item.event)).frame(width: 3) }
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay { RoundedRectangle(cornerRadius: 5).stroke(item.id == selectedID ? Color.accentColor : Color.clear,lineWidth:2) }
                            }.buttonStyle(.plain)
                                .frame(width: max(4,laneWidth-5),height:max(24,CGFloat(item.end-item.start)/60*hourHeight-2))
                                .offset(x:left+CGFloat(item.lane)*laneWidth+2,y:CGFloat(item.start)/60*hourHeight)
                        }
                        if Calendar.current.isDateInToday(date) {
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                let c = Calendar.current.dateComponents([.hour,.minute],from:context.date)
                                let minute = (c.hour ?? 0)*60+(c.minute ?? 0)
                                HStack(spacing: 0) {
                                    Circle().fill(.red).frame(width: 7,height:7)
                                    Rectangle().fill(.red).frame(height:1.5)
                                }.frame(width:max(1,width)).offset(x:left,y:CGFloat(minute)/60*hourHeight)
                            }.allowsHitTesting(false)
                        }
                    }
                }.frame(height:24*hourHeight)
            }
            .onAppear { reader.scrollTo(hourToShow,anchor:.top) }
            .onChange(of: date) { _ in reader.scrollTo(hourToShow,anchor:.top) }
        }
    }
}
@MainActor
private struct EventDetail: View {
    @ObservedObject var model: PlannerModel
    let event: PlannerEvent
    let edit: () -> Void
    @State private var notes: String
    @State private var confirmDelete = false
    init(model: PlannerModel,event: PlannerEvent,edit: @escaping () -> Void) {
        self.model = model; self.event = event; self.edit = edit; _notes = State(initialValue:event.notes)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text(statusLabel(event.status)).font(.caption.weight(.semibold)).foregroundColor(statusColor(event))
                    .padding(6).background(statusColor(event).opacity(0.12),in:Capsule())
                Text(event.title).font(.title2.bold())
                Label(eventTime(event), systemImage: "clock").foregroundColor(.secondary)
                Text(event.startAt.formatted(.dateTime.day().month().year()) + " — " + (event.allDay ? event.endAt.addingTimeInterval(-1) : event.endAt).formatted(.dateTime.day().month().year()))
                    .font(.caption).foregroundColor(.secondary)
                if event.status == .pending && !event.allDay && event.startAt < Date().addingTimeInterval(-86_400) {
                    Label("Минуло понад 24 години. Нагадування не спрацює.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundColor(.orange)
                }
                if !event.description.isEmpty { Text(event.description).textSelection(.enabled) }
                Divider()
                Text("Примітки").font(.headline)
                TextEditor(text: $notes).font(.body).frame(minHeight: 140).padding(3).overlay { RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.25)) }
                Button("Зберегти примітки") { _ = model.saveNotes(id:event.id,text:notes) }
                    .disabled(notes == event.notes)
                Divider()
                if event.status == .fired {
                    Button { model.acknowledge(event.id) } label: { Label("Побачив",systemImage:"checkmark.circle") }
                        .buttonStyle(.borderedProminent)
                }
                if let acknowledgedAt = event.acknowledgedAt { Label("Підтверджено: "+timeLabel(acknowledgedAt),systemImage:"checkmark.circle.fill").font(.caption).foregroundColor(.green) }
                HStack {
                    Button("Редагувати",action:edit)
                    Button("Видалити",role:.destructive) { confirmDelete = true }
                }
            }.padding(19).frame(maxWidth: .infinity,alignment:.leading)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        .confirmationDialog("Видалити подію?",isPresented:$confirmDelete,titleVisibility:.visible) {
            Button("Видалити",role:.destructive) { model.delete(event) }
        }
    }
}
@MainActor
private struct EventEditor: View {
    @ObservedObject var model: PlannerModel
    let context: EditorContext
    @State private var input: EventInput
    @State private var attempted = false
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss
    init(model: PlannerModel, context: EditorContext) { self.model = model; self.context = context; _input = State(initialValue:context.input) }
    private var draft: EventInput { input.fromEditor() }
    private var issues: [EventValidationIssue] { draft.validationIssues }
    private func messages(_ fields: [EventValidationIssue]) -> some View {
        ForEach(issues.filter { fields.contains($0) }, id: \.rawValue) { issue in
            if issue != .titleRequired || attempted {
                Label(issue.localizedDescription, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Помилка: " + issue.localizedDescription)
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text(context.event == nil ? "Нова подія" : "Редагувати подію").font(.title2.bold())
            Form {
                TextField("Назва *",text:$input.title)
                if !attempted && issues.contains(.titleRequired) {
                    Text("Обов'язкове поле").font(.caption).foregroundColor(.secondary)
                }
                messages([.titleRequired, .titleTooLong])
                DatePicker("Початок",selection:$input.startAt,displayedComponents:input.allDay ? [.date] : [.date,.hourAndMinute])
                DatePicker(input.allDay ? "Останній день" : "Кінець",selection:$input.endAt,displayedComponents:input.allDay ? [.date] : [.date,.hourAndMinute])
                messages([.invalidDateRange])
                Toggle("Увесь день (без нагадування)",isOn:$input.allDay)
            }
            if !input.allDay && draft.startAt < Date() {
                Label(draft.startAt < Date().addingTimeInterval(-86_400) ? "Подія старша за 24 години — нагадування не спрацює." : "Час початку вже минув. Нагадування може спрацювати одразу.", systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Text("Опис").font(.headline)
            TextEditor(text:$input.description).frame(height:72).overlay { RoundedRectangle(cornerRadius:5).stroke(Color.secondary.opacity(0.3)) }
            messages([.descriptionTooLong])
            Text("Примітки").font(.headline)
            TextEditor(text:$input.notes).frame(height:90).overlay { RoundedRectangle(cornerRadius:5).stroke(Color.secondary.opacity(0.3)) }
            messages([.notesTooLong])
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle").font(.callout).foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Скасувати") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Зберегти") {
                    attempted = true; saveError = nil
                    guard issues.isEmpty else { return }
                    do { try model.save(draft,id:context.event?.id); dismiss() }
                    catch { saveError = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width:520)
         .onChange(of: input) { _ in saveError = nil }
    }
}
@MainActor
struct ReminderList: View {
    @ObservedObject var model: PlannerModel
    var openEvent: ((PlannerEvent)->Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Нагадування").font(.largeTitle.bold())
            if model.outstanding.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName:"checkmark.circle").font(.system(size: 42)).foregroundColor(.green)
                    Text("Усі нагадування підтверджено").font(.headline)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        ForEach(model.outstanding) { event in
                            VStack(alignment:.leading,spacing:10) {
                                Text(event.title).font(.headline)
                                Text(event.startAt.formatted(.dateTime.day().month().hour().minute())).font(.caption).foregroundColor(.secondary)
                                if !event.notes.isEmpty { Text(event.notes) }
                                HStack {
                                    if let openEvent { Button("До події") { openEvent(event) } }
                                    Spacer()
                                    Button { model.acknowledge(event.id) } label: { Label("Побачив",systemImage:"checkmark.circle") }.buttonStyle(.borderedProminent)
                                }
                            }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
                                .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:10))
                                .overlay { RoundedRectangle(cornerRadius:10).stroke(Color.secondary.opacity(0.15)) }
                        }
                    }
                }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
}
@MainActor
struct ReminderPanel: View {
    @ObservedObject var model: PlannerModel
    var openCalendar: ()->Void
    var body: some View {
        VStack(spacing: 15) {
            ReminderList(model:model)
            Divider()
            HStack { Spacer(); Button("Відкрити календар",action:openCalendar) }
        }.padding(20).frame(minWidth:380,minHeight:260)
            .alert("Daybar",isPresented:Binding(get:{model.errorMessage != nil},set:{if !$0 {model.errorMessage=nil}})) {
                Button("OK") { model.errorMessage=nil }
            } message: { Text(model.errorMessage ?? "") }
    }
}
@MainActor
private struct SettingsPage: View {
    @ObservedObject var model: PlannerModel
    @State private var webhookURL = ""
    @State private var secret = ""
    @State private var popup = true
    @State private var repeats = 3
    @State private var apiEnabled = false
    @State private var login = false
    @State private var busy = false
    @State private var feedback = ""
    @State private var rotate = false
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Налаштування").font(.largeTitle.bold())
                Spacer()
                Button("Зберегти") {
                    busy = true
                    Task {
                        if await model.saveSettings(webhookURL:webhookURL,secret:secret,popup:popup,repeats:repeats,apiEnabled:apiEnabled,launchAtLogin:login) { load(); feedback = "Налаштування збережено" }
                        busy = false
                    }
                }.buttonStyle(.borderedProminent).disabled(busy)
            }
            Form {
                Section("Про Daybar") {
                    UpdateSection(updater: model.updates)
                }
                Section("Календар") {
                    Label("Локальний календар Daybar", systemImage:"internaldrive")
                    Text("Без хмарної синхронізації. Дані доступні офлайн.").foregroundColor(.secondary)
                }
                Section("Нагадування") {
                    Toggle("Відкривати вікно нагадування",isOn:$popup)
                    Stepper("Повторювати кожні \(repeats) хв",value:$repeats,in:1...60)
                    Toggle("Запускати при вході в macOS",isOn:$login)
                    HStack {
                        Text("Системні сповіщення"); Spacer(); Text(model.notificationStatus).foregroundColor(.secondary)
                    }
                    HStack {
                        Button("Запросити дозвіл") { model.notificationManager?.requestPermission() }
                        Button("Тестове сповіщення") {
                            Task {
                                do {
                                    guard let manager = model.notificationManager else { throw DaybarError("Менеджер сповіщень недоступний.") }
                                    try await manager.testNotification()
                                    feedback = "Тестове сповіщення надіслано. Якщо його не видно, перевірте налаштування сповіщень та Focus."
                                } catch { feedback = error.localizedDescription }
                            }
                        }
                    }
                }
                Section("Вихідні вебхуки") {
                    TextField("HTTPS URL",text:$webhookURL)
                    SecureField(model.settings.webhookConfigured ? "Новий ключ (необов'язково)" : "HMAC secret",text:$secret)
                    Text("Якщо URL порожній, надсилання вимкнене. Вебхук містить дані подій та примітки.").foregroundColor(.secondary)
                }
                Section("Локальний API") {
                    Toggle("Дозволити читання подій",isOn:$apiEnabled)
                    Text(model.apiStatus).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    HStack {
                        Button("Копіювати токен") { if model.copyAPIToken() { feedback = "Токен скопійовано" } }
                        Button("Змінити токен") { rotate = true }
                    }
                    Text("Сервер доступний лише на цьому Mac, із Bearer-токеном.").foregroundColor(.secondary)
                }
            }.formStyle(.grouped)
            if !feedback.isEmpty { Text(feedback).font(.caption).foregroundColor(.secondary) }
        }
        .onAppear { load(); model.notificationManager?.refreshPermission() }
        .confirmationDialog("Змінити API-токен?",isPresented:$rotate) {
            Button("Змінити",role:.destructive) { if model.copyAPIToken(rotate:true) { feedback = "Новий токен скопійовано" } }
        } message: { Text("Старий токен перестане працювати.") }
    }
    private func load() {
        let s = model.settings
        webhookURL = s.webhookURL; secret = ""; popup = s.popupEnabled; repeats = s.repeatMinutes; apiEnabled = s.apiEnabled; login = s.launchAtLogin
    }
}
