import Foundation

/// Extracts only lifecycle metadata from the installed Codex JSONL schema.
/// Message content, tool arguments, and reasoning are never decoded.
public enum CodexEventAdapter {
    private struct Envelope: Decodable {
        let type: String
        let timestamp: String
        let payload: Payload?
    }

    private struct Payload: Decodable {
        let type: String?
        let turnID: String?
        let rootTurnID: String?

        enum CodingKeys: String, CodingKey {
            case type
            case turnID = "turn_id"
            case rootTurnID = "root_turn_id"
        }
    }

    public static func event(from line: Data, sessionIdentifier: String) -> AIEvent? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: line),
              envelope.type == "event_msg", let payload = envelope.payload,
              let type = payload.type, let turn = payload.rootTurnID ?? payload.turnID else { return nil }
        let state: AITaskState
        switch type {
        case "task_started": state = .working
        case "task_complete": state = .completed
        case "turn_aborted": state = .cancelled
        default: return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var occurredAt = formatter.date(from: envelope.timestamp)
        if occurredAt == nil {
            formatter.formatOptions = [.withInternetDateTime]
            occurredAt = formatter.date(from: envelope.timestamp)
        }
        guard let occurredAt else { return nil }
        let task = AITaskID(source: .codex, identifier: "\(sessionIdentifier):\(turn)")
        return AIEvent(id: "\(task.identifier):\(type):\(envelope.timestamp)", task: task,
                       state: state, occurredAt: occurredAt)
    }
}
