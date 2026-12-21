import Foundation
import Testing
import YogoCore

@Test func stdoutResponsesMatchOfficialContracts() {
    #expect(HookProbeSanitizer.stdoutResponse(forEvent: "Stop") == "{\"decision\":\"\"}\n")
    #expect(HookProbeSanitizer.stdoutResponse(forEvent: "PreToolUse") == "")
    #expect(HookProbeSanitizer.stdoutResponse(forEvent: "PreInvocation") == "{}\n")
    #expect(HookProbeSanitizer.stdoutResponse(forEvent: "PostInvocation") == "{}\n")
    #expect(HookProbeSanitizer.stdoutResponse(forEvent: "PostToolUse") == "{}\n")
    #expect(HookProbeSanitizer.stdoutResponse(forEvent: "SessionStart") == "{}\n")
}

@Test func sanitizeExtractsCamelCaseSchemaWithoutLeakingSensitiveData() throws {
    let sentinels = [
        "SECRET_USER_PROMPT_991",
        "SECRET_CMD_ARG_882",
        "SECRET_WORKSPACE_PATH_773",
        "SECRET_CWD_664",
        "SECRET_TRANSCRIPT_555",
        "SECRET_ARTIFACT_444",
        "SECRET_CONV_ID_333",
        "SECRET_TOOL_ID_222",
        "SECRET_ERROR_TEXT_111"
    ]

    let payload: [String: Any] = [
        "conversationId": "SECRET_CONV_ID_333",
        "workspacePaths": ["SECRET_WORKSPACE_PATH_773"],
        "transcriptPath": "SECRET_TRANSCRIPT_555",
        "artifactDirectoryPath": "SECRET_ARTIFACT_444",
        "modelName": "auto",
        "lastUserInput": "SECRET_USER_PROMPT_991",
        "hookEventName": "PreToolUse",
        "cwd": "SECRET_CWD_664",
        "stepIdx": 19,
        "invocationNum": 3,
        "initialNumSteps": 10,
        "toolCall": [
            "id": "SECRET_TOOL_ID_222",
            "name": "run_command",
            "args": ["CommandLine": "SECRET_CMD_ARG_882"]
        ],
        "error": "SECRET_ERROR_TEXT_111"
    ]
    let data = try JSONSerialization.data(withJSONObject: payload)
    let record = HookProbeSanitizer.sanitize(stdinData: data, cliEvent: "PreToolUse", now: Date(timeIntervalSince1970: 1_797_820_000))

    #expect(record.validJSONObject == true)
    #expect(record.cliEvent == "PreToolUse")
    #expect(record.hookEventName == "PreToolUse")
    #expect(record.hasConversationId == true)
    #expect(record.hasSessionId == false)
    #expect(record.hasTaskId == false)
    #expect(record.invocationNum == 3)
    #expect(record.initialNumSteps == 10)
    #expect(record.stepIdx == 19)
    #expect(record.hasError == true)
    #expect(record.toolCallKeys == ["args", "id", "name"])
    #expect(record.toolCallName == "run_command")
    #expect(record.hasToolCallId == true)
    #expect(record.keyValueTypes["stepIdx"] == "number")
    #expect(record.keyValueTypes["toolCall"] == "object")
    #expect(record.keyValueTypes["workspacePaths"] == "array")
    #expect(record.topLevelKeys.contains("lastUserInput"))

    let stopPayload: [String: Any] = [
        "hookEventName": "Stop",
        "executionNum": 1,
        "terminationReason": "NO_TOOL_CALL",
        "fullyIdle": true,
        "continuationActive": false,
        "error": ""
    ]
    let stopRecord = HookProbeSanitizer.sanitize(
        stdinData: try JSONSerialization.data(withJSONObject: stopPayload),
        cliEvent: "Stop",
        now: Date(timeIntervalSince1970: 1_797_820_001)
    )
    #expect(stopRecord.executionNum == 1)
    #expect(stopRecord.terminationReason == "NO_TOOL_CALL")
    #expect(stopRecord.fullyIdle == true)
    #expect(stopRecord.continuationActive == false)
    #expect(stopRecord.hasError == false)
    #expect(stopRecord.keyValueTypes["fullyIdle"] == "bool")
    #expect(stopRecord.keyValueTypes["continuationActive"] == "bool")
    #expect(stopRecord.keyValueTypes["executionNum"] == "number")

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let serialized = String(decoding: try encoder.encode(record), as: UTF8.self)
    for sentinel in sentinels {
        #expect(!serialized.contains(sentinel))
    }
}

@Test func sanitizeHandlesEmptyAndMalformedInputSafely() {
    let empty = HookProbeSanitizer.sanitize(stdinData: Data(), cliEvent: "SessionStart")
    #expect(empty.validJSONObject == false)
    #expect(empty.stdinByteCount == 0)
    #expect(empty.topLevelKeys.isEmpty)

    let malformed = HookProbeSanitizer.sanitize(stdinData: Data("not-json".utf8), cliEvent: "PostToolUse")
    #expect(malformed.validJSONObject == false)
    #expect(malformed.stdinByteCount == 8)
    #expect(malformed.cliEvent == "PostToolUse")

    let arrayInput = HookProbeSanitizer.sanitize(stdinData: Data("[1,2,3]".utf8), cliEvent: "PreInvocation")
    #expect(arrayInput.validJSONObject == false)
}
