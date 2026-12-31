import AppKit
import CmdGlideCore

/// Le app installate, con il conteggio d'uso che macOS tiene già per Spotlight. Resta tutto sul Mac.
final class AppCatalog {
    private(set) var apps: [AppEntry] = []
    private var loadedAt = Date.distantPast
    private var loading = false

    func refresh() {
        guard !loading, Date().timeIntervalSince(loadedAt) > 60 else { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.scan()
            DispatchQueue.main.async {
                self.apps = found
                self.loadedAt = Date()
                self.loading = false
            }
        }
    }

    static func scan() -> [AppEntry] {
        let fm = FileManager.default
        let folders = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        var paths = ["/System/Library/CoreServices/Finder.app"]
        for folder in folders {
            for item in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where !item.hasPrefix(".") {
                let path = folder + "/" + item
                if item.hasSuffix(".app") { paths.append(path); continue }
                // Un livello di sottocartelle: Utility, Setapp, Adobe...
                for sub in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where sub.hasSuffix(".app") { paths.append(path + "/" + sub) }
            }
        }
        let own = Bundle.main.bundlePath
        var byName: [String: AppEntry] = [:]
        // I percorsi più corti prima: di due app con lo stesso nome resta quella principale.
        for path in Set(paths).sorted(by: { ($0.count, $0) < ($1.count, $1) }) where path != own {
            let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let item = MDItemCreate(nil, path as CFString)
            func attribute<T>(_ key: String) -> T? { item.flatMap { MDItemCopyAttribute($0, key as CFString) as? T } }
            let name = (attribute("kMDItemDisplayName") ?? file).replacingOccurrences(of: ".app", with: "")
            // Il Finder è sempre aperto, quindi macOS non ne conta gli avvii.
            let uses = file == "Finder" ? 50 : attribute("kMDItemUseCount") ?? 0.0
            if byName[name] == nil { byName[name] = AppEntry(name: name, path: path, uses: uses, alias: file) }
        }
        return Array(byName.values)
    }
}
