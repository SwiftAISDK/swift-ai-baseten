import Foundation
import SwiftAIBaseten
import SwiftAIProvider
import SwiftAITransport
import Testing

// @ai-sdk/baseten 2.1.76, baseten-decision-model.test.ts
@Suite("Baseten Decision V4 upstream requests")
struct BasetenDecisionRequestUpstreamTests {
    @Test func sendsOneSystemOneRequestWithConfiguredHeaders() async throws {
        let (model, transport) = try basetenDecisionSetup()
        var options = basetenDecisionOptions
        options.headers = ["shared": "call"]
        _ = try await model.doDecide(options)

        #expect(model.specificationVersion == "v4")
        #expect(model.providerID == "baseten.decision")
        #expect(model.modelID == basetenDecisionModelID)
        #expect(model.supportedQuestionTypes == [.choice, .score, .boolean])
        let requests = await transport.sendRequests()
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://example.com/v1/systemone")
        #expect(request.headers["authorization"] == "Bearer test-key")
        #expect(request.headers["content-type"] == "application/json")
        #expect(request.headers["x-provider"] == "custom")
        #expect(request.headers["shared"] == "call")
        #expect(request.headers["user-agent"]?.contains("ai-sdk-baseten/2.1.76") == true)
        let expectedQuestions: JSONValue = [
            "team": [
                "type": "choice",
                "instructions": "Which team should handle this?",
                "criteria": ["billing": "Charges, refunds, payment methods", "engineering": "Bugs and outages", "account": .null]
            ],
            "refund": ["type": "noul", "instructions": "Does the customer ask for a refund?"],
            "refund_criteria": [
                "type": "noul",
                "instructions": "Is this a refund request?",
                "criteria": ["true": "The customer wants money back", "false": "Anything else"]
            ],
            "urgency": [
                "type": "score",
                "instructions": "How urgent is this?",
                "criteria": ["Can wait", "Handle today", "Time-sensitive", "Blocking revenue"]
            ]
        ]
        let expected: JSONValue = [
            "model": .string(basetenDecisionModelID),
            "state": .string(basetenDecisionTextState),
            "questions": expectedQuestions
        ]
        #expect(try decodeJSONBody(try #require(request.body)) == expected)
    }

    enum StateScenario: CaseIterable {
        case structuredObject, conversation, mixed

        var input: [AIDecisionStatePart] {
            switch self {
            case .structuredObject, .conversation: [.json(expected)]
            case .mixed: [.text("Ticket:"), .json(["message": "The API is down."])]
            }
        }

        var expected: JSONValue {
            switch self {
            case .structuredObject: ["plan": "business", "message": "Refund me."]
            case .conversation: ["messages": [["role": "user", "content": "Refund me."]]]
            case .mixed: "Ticket:\n{\"message\":\"The API is down.\"}"
            }
        }
    }

    @Test(arguments: StateScenario.allCases)
    func sendsStructuredStateOrNewlineSeparatedText(_ scenario: StateScenario) async throws {
        let (model, transport) = try basetenDecisionSetup()
        var options = basetenDecisionOptions
        options.state = scenario.input
        _ = try await model.doDecide(options)
        #expect(try await basetenDecisionRequestBody(transport)["state"] == scenario.expected)
    }

    @Test func sendsImagesInOneUserMessageInRequestOrder() async throws {
        let (model, transport) = try basetenDecisionSetup(fixture: .image)
        let url = try #require(URL(string: "https://storage.googleapis.com/bucket/photo.jpg"))
        let state: [AIDecisionStatePart] = [
            .text("First screenshot:"),
            .file(mediaType: "image/png", data: .data(basetenDecisionPNG)),
            .json(["page": "checkout"]),
            .file(mediaType: "image/*", data: .base64("iVBORw0KGgo=")),
            .file(mediaType: "image/jpeg", data: .url(url))
        ]
        _ = try await model.doDecide(.init(state: state, questions: basetenDecisionImageQuestions))

        let request = try #require(await transport.sendRequests().first)
        #expect(request.headers["content-type"] == "application/json")
        let expectedContent: [JSONValue] = [
            ["type": "text", "text": "First screenshot:"],
            ["type": "image_url", "image_url": ["url": "data:image/png;base64,iVBORw0KGgo="]],
            ["type": "text", "text": "{\"page\":\"checkout\"}"],
            ["type": "image_url", "image_url": ["url": "data:image/png;base64,iVBORw0KGgo="]],
            ["type": "image_url", "image_url": ["url": "https://storage.googleapis.com/bucket/photo.jpg"]]
        ]
        let expected: JSONValue = ["messages": [["role": "user", "content": .array(expectedContent)]]]
        #expect(try await basetenDecisionRequestBody(transport)["state"] == expected)
    }

    enum UnsupportedFile: CaseIterable {
        case audio, gif, reference

        var part: AIDecisionStatePart {
            switch self {
            case .audio: .file(mediaType: "audio/wav", data: .data(basetenDecisionPNG))
            case .gif: .file(mediaType: "image/gif", data: .data(basetenDecisionPNG))
            case .reference: .file(mediaType: "image/png", data: .reference("file-1"))
            }
        }
    }

    @Test(arguments: UnsupportedFile.allCases)
    func rejectsUnsupportedFilesBeforeHTTP(_ file: UnsupportedFile) async throws {
        let (model, transport) = try basetenDecisionSetup()
        let options = AIDecisionModelV4CallOptions(state: [file.part], questions: basetenDecisionImageQuestions)
        await #expect(throws: AIDecisionUnsupportedFunctionalityError.self) {
            try await model.doDecide(options)
        }
        #expect(await transport.sendRequests().isEmpty)
    }

    @Test func fillsMissingBooleanOutcomeAndOmitsAbsentInstructions() async throws {
        let fixture = try BasetenDecisionFixture.text.json()
        let refund = try #require(fixture["answers"]?["refund"])
        let body = try decisionResponse(fixture: fixture, answers: ["refund": refund])
        let (model, transport) = try basetenDecisionSetup(body: body)
        var options = basetenDecisionOptions
        options.questions = ["refund": .boolean(criteria: ["true": "Wants money back"])]
        _ = try await model.doDecide(options)
        let expected: JSONValue = [
            "refund": ["type": "noul", "criteria": ["true": "Wants money back", "false": .null]]
        ]
        #expect(try await basetenDecisionRequestBody(transport)["questions"] == expected)
    }

    @Test func sendsNullScoreLevels() async throws {
        let fixture = try BasetenDecisionFixture.text.json()
        let urgency = try #require(fixture["answers"]?["urgency"])
        let body = try decisionResponse(fixture: fixture, answers: ["urgency": urgency])
        let (model, transport) = try basetenDecisionSetup(body: body)
        let criteria: [JSONValue] = ["Low", .null, "High"]
        var options = basetenDecisionOptions
        options.questions = ["urgency": .score(criteria: criteria)]
        _ = try await model.doDecide(options)
        let sent = try await basetenDecisionRequestBody(transport)
        #expect(sent["questions"]?["urgency"]?["criteria"] == .array(criteria))
    }

    @Test func rejectsBoxQuestionsBeforeHTTP() async throws {
        let (model, transport) = try basetenDecisionSetup()
        var options = basetenDecisionOptions
        options.questions = ["signature": .box(instructions: "Signature.")]
        await #expect(throws: AIDecisionUnsupportedFunctionalityError.self) {
            try await model.doDecide(options)
        }
        #expect(await transport.sendRequests().isEmpty)
    }

    enum InvalidRequestLimit: CaseIterable {
        case noQuestions, noChoiceOptions, tooManyChoiceOptions, noScoreLevels, tooManyScoreLevels, tooManyOptions, tooManyImages

        var input: AIDecisionModelV4CallOptions {
            var options = basetenDecisionOptions
            switch self {
            case .noQuestions:
                options.questions = [:]
            case .noChoiceOptions:
                options.questions = ["team": .choice(instructions: "Which team should handle this?", criteria: [:])]
            case .tooManyChoiceOptions:
                let criteria = Dictionary(uniqueKeysWithValues: (0..<256).map { (String($0), JSONValue.null) })
                options.questions = ["team": .choice(instructions: "Which team should handle this?", criteria: criteria)]
            case .noScoreLevels:
                options.questions = ["urgency": .score(instructions: "How urgent is this?", criteria: [])]
            case .tooManyScoreLevels:
                let levels = (0..<11).map { JSONValue.string(String($0)) }
                options.questions = ["urgency": .score(instructions: "How urgent is this?", criteria: levels)]
            case .tooManyOptions:
                let refund = AIDecisionQuestion.boolean(instructions: "Does the customer ask for a refund?")
                options.questions = Dictionary(uniqueKeysWithValues: (0..<257).map { (String($0), refund) })
            case .tooManyImages:
                options.questions = basetenDecisionImageQuestions
                options.state = Array(repeating: .file(mediaType: "image/png", data: .data(basetenDecisionPNG)), count: 17)
            }
            return options
        }

        var argument: String {
            switch self {
            case .noQuestions, .tooManyOptions: "questions"
            case .noChoiceOptions, .tooManyChoiceOptions: "questions.team.criteria"
            case .noScoreLevels, .tooManyScoreLevels: "questions.urgency.criteria"
            case .tooManyImages: "state"
            }
        }
    }

    @Test(arguments: InvalidRequestLimit.allCases)
    func rejectsRequestLimitsBeforeHTTP(_ limit: InvalidRequestLimit) async throws {
        let (model, transport) = try basetenDecisionSetup()
        do {
            _ = try await model.doDecide(limit.input)
            Issue.record("Expected an invalid Baseten decision request.")
        } catch AIError.invalidArgument(let argument, _) {
            #expect(argument == limit.argument)
        }
        #expect(await transport.sendRequests().isEmpty)
    }

    @Test func warnsAboutUnsupportedSettingsAndKeepsRequestShape() async throws {
        let (model, transport) = try basetenDecisionSetup()
        var options = basetenDecisionOptions
        options.maxOutputTokens = 10
        options.reasoning = "low"
        options.providerOptions = ["baseten": ["serviceTier": "flex"]]
        let result = try await model.doDecide(options)
        #expect(result.warnings == [
            .init(type: "unsupported", feature: "maxOutputTokens"),
            .init(type: "unsupported", feature: "reasoning"),
            .init(type: "unsupported", feature: "providerOptions.baseten.serviceTier")
        ])
        let fields = try #require(try await basetenDecisionRequestBody(transport).objectValue)
        #expect(Set(fields.keys) == ["model", "state", "questions"])
    }
}

let basetenDecisionPNG = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
let basetenDecisionModelID = "decision-models/baseten-bison-latest"
let basetenDecisionTextState = "I was charged twice for my subscription. Please refund the duplicate charge today."
let basetenDecisionImageQuestions: [String: AIDecisionQuestion] = [
    "red": .boolean(instructions: "Is this image predominantly red?")
]
let basetenDecisionOptions = AIDecisionModelV4CallOptions(
    state: [.text(basetenDecisionTextState)],
    questions: [
        "team": .choice(
            instructions: "Which team should handle this?",
            criteria: ["billing": "Charges, refunds, payment methods", "engineering": "Bugs and outages", "account": .null]
        ),
        "refund": .boolean(instructions: "Does the customer ask for a refund?"),
        "refund_criteria": .boolean(
            instructions: "Is this a refund request?",
            criteria: ["true": "The customer wants money back", "false": "Anything else"]
        ),
        "urgency": .score(
            instructions: "How urgent is this?",
            criteria: ["Can wait", "Handle today", "Time-sensitive", "Blocking revenue"]
        )
    ]
)

enum BasetenDecisionFixture: String {
    case text = "decisions"
    case image = "decisions-image"

    func data() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: rawValue, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func json() throws -> JSONValue { try decodeJSONBody(data()) }
}

func decisionResponse(fixture: JSONValue, answers: [String: JSONValue]) throws -> JSONValue {
    var fields = try #require(fixture.objectValue)
    fields["answers"] = .object(answers)
    return .object(fields)
}

func basetenDecisionSetup(
    fixture: BasetenDecisionFixture = .text,
    body: JSONValue? = nil,
    status: Int = 200
) throws -> (any AIDecisionModelV4, RecordingTransport) {
    let data = try body.map(encodeJSONBody) ?? fixture.data()
    let transport = RecordingTransport(response: AIHTTPResponse(
        statusCode: status,
        headers: ["content-type": "application/json", "x-trace": "trace-1"],
        body: data
    ))
    let provider = try BasetenProvider(configuration: .init(
        apiKey: "test-key",
        baseURL: "https://example.com/v1/",
        headers: ["x-provider": "custom", "shared": "provider"],
        transport: transport
    ))
    return (provider.decisionModel(basetenDecisionModelID), transport)
}

func basetenDecisionRequestBody(_ transport: RecordingTransport) async throws -> JSONValue {
    let request = try #require(await transport.sendRequests().first)
    return try decodeJSONBody(try #require(request.body))
}
