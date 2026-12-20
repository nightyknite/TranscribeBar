import Foundation

// Japanese strings used as identifiers in existing databases must stay stable.
// Only resolve app-owned labels, never user-entered content.
enum AppLanguage {
    static let english: Bool = {
        #if TESTING
        return ProcessInfo.processInfo.environment["TRANSCRIBEBAR_TEST_LANGUAGE"] == "en"
        #else
        return Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.preferredLocalizations.first == "en"
        #endif
    }()

    static let resources: Bundle? = {
        #if TESTING
        return Bundle(path: URL.currentDirectory().appending(path:"Resources/en.lproj").path)
        #else
        return Bundle.main
        #endif
    }()

    static func voiceLabel(_ id: String) -> String {
        english && id.hasPrefix("話者") ? "Speaker " + id.dropFirst(2) : id
    }

    static func source(_ name: String) -> String {
        if name.hasPrefix("引継ぎ・") { return ui("引継ぎ・") + name.dropFirst("引継ぎ・".count) }
        return ui(name)
    }
}

func ui(_ key: String) -> String {
    guard AppLanguage.english else { return key }
    return AppLanguage.resources?.localizedString(forKey:key, value:key, table:nil) ?? key
}
