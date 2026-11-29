import SwiftAIProvider

struct BasetenDecisionResponse: Decodable {
    let model: String?
    let answers: [String: Answer]
    let usage: Usage?

    var metadata: JSONValue {
        [
            "confidence": .object(answers.compactMapValues { $0.confidence.map(JSONValue.number) }),
            "legend": .object(answers.compactMapValues(\.legend))
        ]
    }

    struct Usage: Decodable {
        let inputTokens: Double?
        let outputTokens: Double?

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
        }

        var tokens: AIDecisionModelUsage {
            .init(inputTokens: inputTokens.flatMap(Int.init(exactly:)), outputTokens: outputTokens.flatMap(Int.init(exactly:)))
        }
    }

    struct Answer: Decodable {
        let value: AIDecisionAnswer
        let confidence: Double?
        let legend: JSONValue?

        enum CodingKeys: String, CodingKey {
            case type, noul, choice, score, probabilities, confidence, legend
        }

        enum Kind: String, Decodable { case noul, choice, score }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try fields.decode(Kind.self, forKey: .type)
            confidence = kind == .noul ? nil : try fields.decodeIfPresent(Probability.self, forKey: .confidence)?.value
            legend = kind == .score ? try fields.decodeIfPresent([String: JSONValue].self, forKey: .legend).map(JSONValue.object) : nil
            switch kind {
            case .noul:
                value = .boolean(probability: try fields.decode(Probability.self, forKey: .noul).value)
            case .choice:
                let choice = try fields.decode(String.self, forKey: .choice)
                let probabilities = try fields.decode([String: Probability].self, forKey: .probabilities)
                value = .choice(choice: choice, probabilities: probabilities.mapValues(\.value))
            case .score:
                let score = try fields.decode(Double.self, forKey: .score)
                let probabilities = try fields.decode([String: Probability].self, forKey: .probabilities)
                value = .score(score: score, probabilities: probabilities.mapValues(\.value))
            }
        }
    }
}

private struct Probability: Decodable {
    let value: Double

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try container.decode(Double.self)
        guard (0...1).contains(value) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a probability between 0 and 1.")
        }
    }
}
