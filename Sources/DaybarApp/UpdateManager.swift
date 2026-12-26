import AppKit
import Combine
import DaybarCore
import Foundation
import SwiftUI

@MainActor
final class UpdateManager: ObservableObject {
    @Published private(set) var available: DaybarUpdate?
    @Published private(set) var busy = false
    @Published private(set) var status = "Перевірте наявність нової версії."
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "невідома"

    func check() async {
        guard !busy else { return }
        busy = true; available = nil; status = "Перевіряємо GitHub Releases…"
        defer { busy = false }
        do {
            var request = URLRequest(url:UpdateCatalog.releasesURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField:"Accept")
            request.setValue("Daybar/\(version)", forHTTPHeaderField:"User-Agent")
            let session = secureSession()
            defer { session.finishTasksAndInvalidate() }
            let (data,response) = try await session.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DaybarError("GitHub недоступний. Спробуйте пізніше.") }
            available = try UpdateCatalog.latest(in:data,current:version)
            status = available.map { "Доступна версія \($0.version)" } ?? "Новішої перевіреної версії не знайдено."
        } catch { status = "Перевірка не вдалася: \(error.localizedDescription)" }
    }
    func install() async {
        guard !busy, let update = available else { return }
        busy = true; status = "Завантажуємо й перевіряємо \(update.version)…"
        defer { busy = false }
        let installedApp = Bundle.main.bundleURL
        let installedVersion = version
        do {
            try await Task.detached(priority:.userInitiated) {
                try await UpdateInstaller.install(update, replacing:installedApp, currentVersion:installedVersion)
            }.value
            available = nil; status = "Оновлення встановлено. Перезапуск…"
            // The helper uses only a fixed system command and waits for this process to exit.
            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath:"/bin/sh")
            launcher.arguments = ["-c", #"n=0; while [ "$n" -lt 80 ]; do if ! /bin/kill -0 "$1" 2>/dev/null; then exec /usr/bin/open -n "$2"; fi; /bin/sleep 0.25; n=$((n+1)); done; exit 1"#, "daybar-relaunch", String(ProcessInfo.processInfo.processIdentifier), installedApp.path]
            do { try launcher.run(); NSApp.terminate(nil) }
            catch { status = "Оновлення встановлено. Закрийте Daybar та відкрийте його з Applications." }
        } catch { status = "Оновлення не встановлено: \(error.localizedDescription). Можна відкрити GitHub Releases." }
    }
}

private final class ReleaseRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, url.scheme == "https",
              let host = url.host, ["release-assets.githubusercontent.com", "objects.githubusercontent.com", "github.com"].contains(host),
              url.user == nil, url.password == nil else { completionHandler(nil); return }
        completionHandler(request)
    }
}

private enum UpdateInstaller {
    static func install(_ update: DaybarUpdate, replacing app: URL, currentVersion: String) async throws {
        let fm = FileManager.default
        let installed = app.standardizedFileURL
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications",isDirectory:true).standardizedFileURL
        let parent = installed.deletingLastPathComponent()
        guard installed.lastPathComponent == "Daybar.app",
              parent.path == "/Applications" || parent.path == homeApps.path,
              installed.resolvingSymlinksInPath().path == installed.path,
              fm.isWritableFile(atPath:parent.path) else {
            throw DaybarError("Перемістіть Daybar до Applications; папка має бути доступна для запису.")
        }
        guard let installedNumber = ReleaseVersion(currentVersion), let newNumber = ReleaseVersion(update.version), newNumber > installedNumber else {
            throw DaybarError("Оновлення повинно мати новішу версію.")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 120
        let session = URLSession(configuration:config, delegate:ReleaseRedirectDelegate(), delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (download,response) = try await session.download(from:update.downloadURL)
        defer { try? fm.removeItem(at:download) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DaybarError("Не вдалося завантажити DMG.") }
        let length = try download.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
        guard length == update.byteCount, length > 0, length <= UpdateCatalog.maximumBytes,
              UpdateCatalog.verify(try Data(contentsOf:download, options:.mappedIfSafe), update:update) else {
            throw DaybarError("SHA-256 або розмір файлу не збігається. Оновлення відхилено.")
        }
        let work = try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:installed,create:true)
        defer { try? fm.removeItem(at:work) }
        let image = work.appendingPathComponent("Daybar.dmg")
        try fm.moveItem(at:download,to:image)
        let mount = work.appendingPathComponent("mount",isDirectory:true)
        try fm.createDirectory(at:mount,withIntermediateDirectories:true)
        try run("/usr/bin/hdiutil",["verify",image.path])
        try run("/usr/bin/hdiutil",["attach","-nobrowse","-readonly","-noautoopen","-mountpoint",mount.path,image.path])
        let source = mount.appendingPathComponent("Daybar.app",isDirectory:true)
        let staged = work.appendingPathComponent("Daybar.app",isDirectory:true)
        do {
            try validateBundle(source, version:update.version)
            try fm.copyItem(at:source,to:staged)
            try run("/usr/bin/hdiutil",["detach",mount.path])
        } catch {
            try? run("/usr/bin/hdiutil",["detach",mount.path])
            throw error
        }
        try validateBundle(staged, version:update.version)
        // Do not suppress Gatekeeper or carry forward the old approval. Treat the new bundle as downloaded software.
        let quarantine = "0081;\(String(Int(Date().timeIntervalSince1970),radix:16));Daybar;\(UUID().uuidString)"
        try run("/usr/bin/xattr",["-w","com.apple.quarantine",quarantine,staged.path])
        let support = try fm.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let backups = support.appendingPathComponent("Daybar/UpdateBackups",isDirectory:true)
        try fm.createDirectory(at:backups,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let backup = backups.appendingPathComponent("Daybar-\(currentVersion)-\(UUID().uuidString).app")
        try fm.copyItem(at:installed,to:backup)
        do {
            _ = try fm.replaceItemAt(installed,withItemAt:staged,backupItemName:nil,options:[.usingNewMetadataOnly])
        } catch {
            if !fm.fileExists(atPath:installed.path) { try? fm.copyItem(at:backup,to:installed) }
            throw error
        }
    }

    private static func validateBundle(_ app: URL, version: String) throws {
        let fm = FileManager.default
        let root = app.resolvingSymlinksInPath()
        let contents = root.appendingPathComponent("Contents",isDirectory:true)
        let binary = contents.appendingPathComponent("MacOS/Daybar")
        let info = contents.appendingPathComponent("Info.plist")
        guard try app.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]).isDirectory == true,
              !(try app.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink ?? true),
              binary.resolvingSymlinksInPath().path == binary.path,
              info.resolvingSymlinksInPath().path == info.path,
              let plist = try PropertyListSerialization.propertyList(from:Data(contentsOf:info),format:nil) as? [String:Any],
              plist["CFBundleIdentifier"] as? String == "com.daybar.planner.native",
              plist["CFBundleExecutable"] as? String == "Daybar",
              plist["CFBundleShortVersionString"] as? String == version,
              fm.isExecutableFile(atPath:binary.path) else { throw DaybarError("Оновлення не є очікуваним пакетом Daybar.") }
        let handle = try FileHandle(forReadingFrom:binary)
        defer { try? handle.close() }
        guard UpdateCatalog.isARM64Executable(try handle.read(upToCount:8) ?? Data()) else { throw DaybarError("Оновлення не має архітектури ARM64.") }
        try run("/usr/bin/codesign",["--verify","--deep","--strict",app.path])
    }
    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw DaybarError("Не вдалося виконати перевірку \(URL(fileURLWithPath:executable).lastPathComponent) (\(process.terminationStatus)).") }
    }
}

@MainActor
struct UpdateSection: View {
    @ObservedObject var updater: UpdateManager
    @State private var confirm = false
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Версія \(updater.version)").font(.headline)
                Spacer()
                if updater.busy { ProgressView().controlSize(.small) }
                Button("Перевірити оновлення") { Task { await updater.check() } }.disabled(updater.busy)
            }
            Text(updater.status).font(.caption).foregroundColor(.secondary).fixedSize(horizontal:false,vertical:true)
            if let update = updater.available {
                Button("Оновити до \(update.version)") { confirm = true }.buttonStyle(.borderedProminent).disabled(updater.busy)
                if update.isPreview { Text("Тестовий реліз").font(.caption).foregroundColor(.orange) }
            }
            Link("GitHub Releases", destination:URL(string:"https://github.com/viacheslavprokosa/daybar/releases")!)
        }
        .confirmationDialog("Встановити оновлення Daybar?",isPresented:$confirm,titleVisibility:.visible) {
            Button("Оновити й перезапустити") { Task { await updater.install() } }
        } message: {
            Text("Завантажимо версію з вашого GitHub, перевіримо SHA-256 та пакет. Дані календаря залишаться. Apple може повторно попросити дозволити запуск ненотаризованого застосунку.")
        }
    }
}
