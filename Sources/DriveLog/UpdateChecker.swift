import AppKit

@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var checking = false
    private var started = false

    func check(manual: Bool) {
        guard !checking, manual || !started else { return }
        started = true
        checking = true
        Task {
            defer { checking = false }
            do {
                guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
                    throw UpdateError.missingVersion
                }
                let endpoint = URL(string: "https://api.github.com/repos/VMBindraban/kilometr/releases/latest")!
                var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.unavailable }
                let release = try JSONDecoder().decode(Release.self, from: data)
                if try Self.isNewer(release.tag_name, than: installed) {
                    let alert = NSAlert()
                    alert.messageText = "Kilometr \(release.tag_name) is available"
                    alert.informativeText = "You’re running version \(installed). Download the update from the GitHub release page."
                    alert.addButton(withTitle: "View Release")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn {
                        let releases = URL(string: "https://github.com/VMBindraban/kilometr/releases/tag/")!
                        NSWorkspace.shared.open(releases.appendingPathComponent(release.tag_name))
                    }
                } else if manual {
                    show("You’re up to date", message: "Kilometr \(installed) is current.")
                }
            } catch {
                if manual { show("Couldn’t check for updates", message: error.localizedDescription) }
            }
        }
    }

    private struct Release: Decodable { let tag_name: String }

    private enum UpdateError: LocalizedError {
        case missingVersion, unavailable, invalidTag
        var errorDescription: String? {
            switch self {
            case .missingVersion: "Open the built Kilometr.app to check its installed version."
            case .unavailable: "GitHub couldn’t provide the latest release. Try again later."
            case .invalidTag: "The release version couldn’t be compared with the installed version."
            }
        }
    }

    static func isNewer(_ tag: String, than installed: String) throws -> Bool {
        func components(_ value: String) throws -> [Int] {
            let digits = value.hasPrefix("v") ? value.dropFirst() : value[...]
            var result = try digits.split(separator: ".", omittingEmptySubsequences: false).map { part in
                guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(part)
                else { throw UpdateError.invalidTag }
                return number
            }
            while result.last == 0 { result.removeLast() }
            return result
        }
        let remote = try components(tag)
        return try components(installed).lexicographicallyPrecedes(remote)
    }

    private func show(_ title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
