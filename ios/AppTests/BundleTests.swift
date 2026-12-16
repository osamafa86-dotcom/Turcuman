import Foundation
import Testing

/// The built app's Info.plist and the design files bundled with it. The tests run hosted by the app,
/// so `Bundle.main` is the app bundle.
struct BundleTests {
    @Test func microphoneUsageDescriptionIsMicBody() throws {
        let text = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        #expect(text == (try arabicString("mic.body")))
    }

    @Test func displayNameIsAppName() throws {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        #expect(name == (try arabicString("app.name")))
    }

    @Test func designFilesAreBundled() throws {
        let strings = try bundledJSON("strings")
        #expect(strings.count == 75)
        let tokens = try bundledJSON("tokens")
        #expect(Set(tokens.keys) == ["color", "space", "radius", "type"])
    }

    @Test func buildValuesArePresentAsStrings() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "EngineHost") is String)
        #expect(Bundle.main.object(forInfoDictionaryKey: "AppToken") is String)
    }

    /// ENGINE_PATH is set only in Config/Base.xcconfig, so this proves that file is applied and that its
    /// build settings reach the Info.plist (an undefined setting would expand to "").
    @Test func enginePathComesFromBaseXcconfig() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "EnginePath") as? String == "/v1/session")
    }
}

private func bundledJSON(_ name: String) throws -> [String: Any] {
    let url = try #require(Bundle.main.url(forResource: name, withExtension: "json"))
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    return try #require(object as? [String: Any])
}

private func arabicString(_ key: String) throws -> String {
    let entry = try #require(try bundledJSON("strings")[key] as? [String: String])
    return try #require(entry["ar"])
}
