import Foundation
import Testing
import YogoCore

@Test func inputMethodClassifierCoversMacOSSourcesAndSubmodes() {
    let cases: [(InputMethodSourceDescriptor, InputMethodState)] = [
        (InputMethodSourceDescriptor(sourceID: "com.apple.keylayout.ABC", languages: ["en"], isASCIICapable: true), .english),
        (InputMethodSourceDescriptor(sourceID: "com.apple.keylayout.US", languages: ["en"], isASCIICapable: true), .english),
        (InputMethodSourceDescriptor(sourceID: "com.apple.inputmethod.SCIM.ITABC", inputModeID: "com.apple.inputmethod.SCIM.ITABC", localizedName: "拼音 - 简体", languages: ["zh-Hans"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "com.apple.inputmethod.SCIM.Shuangpin", localizedName: "双拼 - 简体", languages: ["zh-Hans"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "com.apple.inputmethod.SCIM.WBX", localizedName: "五笔 - 简体", languages: ["zh-Hans"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "com.apple.inputmethod.TCIM.Zhuyin", localizedName: "注音", languages: ["zh-Hant"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "com.apple.inputmethod.TCIM.Cangjie", localizedName: "仓颉", languages: ["zh-Hant"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "com.tencent.inputmethod.wetype.pinyin", inputModeID: "com.tencent.inputmethod.wetype.pinyin.chinese", localizedName: "微信输入法", languages: ["zh-Hans"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "com.tencent.inputmethod.wetype.pinyin", inputModeID: "com.tencent.inputmethod.wetype.pinyin.english", localizedName: "微信输入法", languages: ["zh-Hans"]), .english),
        (InputMethodSourceDescriptor(sourceID: "com.sogou.inputmethod.sogou.pinyin", localizedName: "搜狗拼音", languages: ["zh-Hans"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "im.rime.inputmethod.Squirrel.Hans", localizedName: "鼠须管", languages: ["zh-Hans"]), .chinese),
        (InputMethodSourceDescriptor(sourceID: "com.apple.inputmethod.SCIM", inputModeID: "com.apple.inputmethod.SCIM.English", localizedName: "ABC", languages: ["zh-Hans"]), .english),
        (InputMethodSourceDescriptor(sourceID: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", localizedName: "Hiragana", languages: ["ja"], isASCIICapable: false), .other)
    ]

    for (descriptor, expected) in cases {
        #expect(InputMethodClassifier.classify(descriptor) == expected, "Source \(descriptor.sourceID) / \(descriptor.inputModeID ?? "nil")")
    }
}

@Test func inputMethodRendererProducesHighContrastPixelsOnlyGlyphs() throws {
    let black = RGBColor(red: 0, green: 0, blue: 0)

    let zh = try InputMethodIndicatorRenderer.frame(for: .chinese)
    #expect(zh.keys == nil)
    let zhPixels = try #require(zh.pixels)
    #expect(zhPixels.count == 36)
    // Inner openings (row 2, col 2 = 14) and (row 2, col 4 = 16) must stay dark.
    #expect(zhPixels[14] == black)
    #expect(zhPixels[16] == black)
    #expect(zhPixels[3] == InputMethodIndicatorRenderer.chineseColor)
    #expect(zhPixels[15] == InputMethodIndicatorRenderer.chineseColor)
    #expect(zhPixels[33] == InputMethodIndicatorRenderer.chineseColor)
    #expect(zhPixels.filter { $0 != black }.count == InputMethodIndicatorRenderer.chinesePixels.count)

    let en = try InputMethodIndicatorRenderer.frame(for: .english)
    #expect(en.keys == nil)
    let enPixels = try #require(en.pixels)
    #expect(enPixels.count == 36)
    #expect(enPixels[2] == InputMethodIndicatorRenderer.englishColor)
    #expect(enPixels[19] == InputMethodIndicatorRenderer.englishColor)
    #expect(enPixels.filter { $0 != black }.count == InputMethodIndicatorRenderer.englishPixels.count)

    let other = try InputMethodIndicatorRenderer.frame(for: .other)
    #expect(other.keys == nil)
    #expect(other.pixels?.filter { $0 != black }.count == InputMethodIndicatorRenderer.otherPixels.count)
}

@Test func appPreferencesDefaultsInputMethodIndicatorModeForLegacyConfig() throws {
    let legacyJSON = """
    {
      "animations": [],
      "defaultSceneID": "default",
      "preferences": {
        "disturbancePolicy": "dotMatrixWithUrgentBacklight",
        "enableAIMonitoring": true,
        "enableInputActions": true,
        "enableInputMethodIndicator": true,
        "enableKnobFeedback": true,
        "enableMultiTaskDashboard": true,
        "launchAtLogin": false,
        "preferredTransport": "wired"
      },
      "scenes": [
        { "actionRules": [], "appBundleIdentifiers": [], "id": "default", "name": "默认场景" }
      ],
      "triggers": [],
      "version": 1
    }
    """

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(YogoConfiguration.self, from: Data(legacyJSON.utf8))
    #expect(decoded.preferences.enableInputMethodIndicator == true)
    #expect(decoded.preferences.inputMethodIndicatorMode == .transientOnSwitch)
}
