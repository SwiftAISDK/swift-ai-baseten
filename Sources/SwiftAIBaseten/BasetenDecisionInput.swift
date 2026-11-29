import SwiftAIProvider
import SwiftAIProviderUtilities

private let supportedBasetenImageTypes: Set<String> = ["image/jpeg", "image/png", "image/webp"]

func basetenDecisionBody(modelID: String, options: AIDecisionModelV4CallOptions) throws -> JSONValue {
    guard !options.questions.isEmpty else {
        throw AIError.invalidArgument(argument: "questions", message: "Baseten decisions require at least one question.")
    }
    var questions: [String: JSONValue] = [:]
    var optionCount = 0
    for (id, question) in options.questions {
        let (value, count) = try basetenDecisionQuestion(question, id: id)
        questions[id] = value
        optionCount += count
    }
    guard optionCount <= 512 else {
        throw AIError.invalidArgument(
            argument: "questions",
            message: "Baseten decisions support at most 512 options across all questions. Each boolean question counts as two."
        )
    }
    return [
        "model": .string(modelID),
        "state": try basetenDecisionState(options.state),
        "questions": .object(questions)
    ]
}

private func basetenDecisionQuestion(_ question: AIDecisionQuestion, id: String) throws -> (JSONValue, Int) {
    var fields: [String: JSONValue] = [:]
    if question.instructions != .null {
        fields["instructions"] = question.instructions
    }
    let count: Int
    switch question {
    case let .boolean(_, criteria):
        fields["type"] = "noul"
        if let criteria {
            fields["criteria"] = [
                "true": criteria["true"] ?? .null,
                "false": criteria["false"] ?? .null
            ]
        }
        count = 2
    case let .choice(_, criteria):
        count = criteria.count
        guard (1...255).contains(count) else {
            throw AIError.invalidArgument(
                argument: "questions.\(id).criteria",
                message: "Baseten Choice questions support 1 to 255 options."
            )
        }
        fields["type"] = "choice"
        fields["criteria"] = .object(criteria)
    case let .score(_, criteria):
        count = criteria.count
        guard (1...10).contains(count) else {
            throw AIError.invalidArgument(
                argument: "questions.\(id).criteria",
                message: "Baseten Score questions support 1 to 10 levels."
            )
        }
        fields["type"] = "score"
        fields["criteria"] = .array(criteria)
    case .box:
        throw AIDecisionUnsupportedFunctionalityError(functionality: "Baseten decision Box questions")
    }
    return (.object(fields), count)
}

private func basetenDecisionState(_ state: [AIDecisionStatePart]) throws -> JSONValue {
    var values: [JSONValue] = []
    for part in state {
        switch part {
        case let .text(text): values.append(.string(text))
        case let .json(value): values.append(value)
        case .file: return try basetenDecisionConversation(state)
        }
    }
    if values.count == 1, let value = values.first {
        switch value {
        case .string, .object, .array: return value
        default: break
        }
    }
    let rendered = try values.map(basetenDecisionText)
    return .string(rendered.joined(separator: "\n"))
}

private func basetenDecisionConversation(_ state: [AIDecisionStatePart]) throws -> JSONValue {
    var imageCount = 0
    let content: [JSONValue] = try state.map { part in
        switch part {
        case let .text(text):
            return ["type": "text", "text": .string(text)]
        case let .json(value):
            return ["type": "text", "text": .string(try basetenDecisionText(value))]
        case let .file(mediaType, data, _, _):
            imageCount += 1
            let url = try basetenDecisionImageURL(mediaType: mediaType, data: data)
            return ["type": "image_url", "image_url": ["url": .string(url)]]
        }
    }
    guard imageCount <= 16 else {
        throw AIError.invalidArgument(argument: "state", message: "Baseten decisions support at most 16 images per request.")
    }
    return ["messages": [["role": "user", "content": .array(content)]]]
}

private func basetenDecisionText(_ value: JSONValue) throws -> String {
    if let text = value.stringValue { return text }
    return try decisionJSONText(value)
}

private func basetenDecisionImageURL(mediaType: String, data: AIDecisionFileData) throws -> String {
    guard topLevelMediaType(mediaType) == "image" else {
        throw AIDecisionUnsupportedFunctionalityError(functionality: "Baseten decision file media type: \(mediaType)")
    }
    let base64: String
    let resolvedMediaType: String?
    switch data {
    case let .url(url):
        return url.absoluteString
    case let .data(bytes):
        base64 = bytes.base64EncodedString()
        resolvedMediaType = isFullMediaType(mediaType) ? mediaType : detectMediaType(data: bytes, topLevelType: "image")
    case let .base64(encoded):
        base64 = encoded
        resolvedMediaType = isFullMediaType(mediaType) ? mediaType : detectMediaType(base64: encoded, topLevelType: "image")
    case .reference:
        throw AIDecisionUnsupportedFunctionalityError(functionality: "Baseten decision file input: reference")
    }
    guard let resolvedMediaType, supportedBasetenImageTypes.contains(resolvedMediaType) else {
        throw AIDecisionUnsupportedFunctionalityError(
            functionality: "Baseten decision image media type: \(resolvedMediaType ?? mediaType)"
        )
    }
    return "data:\(resolvedMediaType);base64,\(base64)"
}
