import Foundation
import SwiftAIBaseten
import SwiftAIProvider
import SwiftAITransport
import Testing

// @ai-sdk/baseten 2.1.76, baseten-decision-model.test.ts
@Suite("Baseten Decision V4 upstream responses")
struct BasetenDecisionResponseUpstreamTests {
    @Test func mapsAnswersUsageConfidenceLegendsAndResponseMetadata() async throws {
        let (model, _) = try basetenDecisionSetup()
        let fixture = try BasetenDecisionFixture.text.json()
        let answers = try #require(fixture["answers"]?.objectValue)
        let team = try #require(answers["team"])
        let urgency = try #require(answers["urgency"])
        let teamProbabilities = try #require(team["probabilities"]?.objectValue).compactMapValues(\.doubleValue)
        let urgencyProbabilities = try #require(urgency["probabilities"]?.objectValue).compactMapValues(\.doubleValue)
        let expectedAnswers: [String: AIDecisionAnswer] = [
            "team": .choice(choice: "billing", probabilities: teamProbabilities),
            "refund": .boolean(probability: try #require(answers["refund"]?["noul"]?.doubleValue)),
            "refund_criteria": .boolean(probability: try #require(answers["refund_criteria"]?["noul"]?.doubleValue)),
            "urgency": .score(score: try #require(urgency["score"]?.doubleValue), probabilities: urgencyProbabilities)
        ]
        let expectedConfidence: JSONValue = [
            "team": try #require(team["confidence"]),
            "urgency": try #require(urgency["confidence"])
        ]
        let expectedLegend: JSONValue = ["urgency": try #require(urgency["legend"])]
        let expectedMetadata: [String: JSONValue] = [
            "baseten": ["confidence": expectedConfidence, "legend": expectedLegend]
        ]

        let result = try await model.doDecide(basetenDecisionOptions)

        #expect(result.answers == expectedAnswers)
        #expect(result.rounding == nil)
        #expect(result.usage == .init(inputTokens: 295, outputTokens: 4))
        #expect(result.warnings.isEmpty)
        #expect(result.providerMetadata == expectedMetadata)
        #expect(result.response?.modelID == "decision-models/baseten-bison-31b-latest")
        #expect(result.response?.headers["x-trace"] == "trace-1")
        #expect(result.response?.body == fixture)
    }

    @Test func leavesUsageAbsentWhenMissing() async throws {
        let fixture = try BasetenDecisionFixture.text.json()
        var response = try #require(fixture.objectValue)
        response.removeValue(forKey: "usage")
        let (model, _) = try basetenDecisionSetup(body: .object(response))
        #expect(try await model.doDecide(basetenDecisionOptions).usage == nil)
    }

    @Test func reportsImageRequestUsageIncludingImageTokens() async throws {
        let (model, _) = try basetenDecisionSetup(fixture: .image)
        let fixture = try BasetenDecisionFixture.image.json()
        let probability = try #require(fixture["answers"]?["red"]?["noul"]?.doubleValue)
        let state: [AIDecisionStatePart] = [
            .text("Look at the image."),
            .file(mediaType: "image/png", data: .data(basetenDecisionPNG))
        ]
        let result = try await model.doDecide(.init(state: state, questions: basetenDecisionImageQuestions))
        #expect(result.answers == ["red": .boolean(probability: probability)])
        #expect(result.usage == .init(inputTokens: 729, outputTokens: 1))
    }

    enum AnswerSet: CaseIterable {
        case empty, extra, missing

        func answers(_ originals: [String: JSONValue]) throws -> [String: JSONValue] {
            switch self {
            case .empty:
                return [:]
            case .extra:
                var answers = originals
                answers["extra"] = try #require(originals["refund"])
                return answers
            case .missing:
                return ["team": try #require(originals["team"]), "urgency": try #require(originals["urgency"])]
            }
        }
    }

    @Test(arguments: AnswerSet.allCases)
    func rejectsMissingAndUnexpectedAnswers(_ scenario: AnswerSet) async throws {
        let fixture = try BasetenDecisionFixture.text.json()
        let originals = try #require(fixture["answers"]?.objectValue)
        let response = try decisionResponse(fixture: fixture, answers: scenario.answers(originals))
        let (model, _) = try basetenDecisionSetup(body: response)
        await #expect(throws: AIError.invalidResponse(
            provider: "baseten.decision",
            message: "Baseten must return exactly one answer for every question."
        )) {
            try await model.doDecide(basetenDecisionOptions)
        }
    }

    enum MalformedAnswer: CaseIterable {
        case outOfRangeProbability, missingProbabilities, unknownType

        func answers(_ originals: [String: JSONValue]) -> [String: JSONValue] {
            var answers = originals
            switch self {
            case .outOfRangeProbability: answers["refund"] = ["type": "noul", "noul": 1.01]
            case .missingProbabilities: answers["team"] = ["type": "choice", "choice": "billing"]
            case .unknownType: answers["refund"] = ["type": "box", "box": .null]
            }
            return answers
        }
    }

    @Test(arguments: MalformedAnswer.allCases)
    func rejectsMalformedNativeResponsesAsAPIErrors(_ scenario: MalformedAnswer) async throws {
        let fixture = try BasetenDecisionFixture.text.json()
        let originals = try #require(fixture["answers"]?.objectValue)
        let response = try decisionResponse(fixture: fixture, answers: scenario.answers(originals))
        let (model, _) = try basetenDecisionSetup(body: response)
        do {
            _ = try await model.doDecide(basetenDecisionOptions)
            Issue.record("Expected a malformed response error.")
        } catch let error as AIError {
            let apiError = try #require(error.apiCallError)
            #expect(apiError.provider == "baseten.decision")
            #expect(apiError.statusCode == 200)
            #expect(apiError.isRetryable == false)
            #expect(apiError.responseHeaders["x-trace"] == "trace-1")
        }
    }

    @Test func preservesBasetenValidationErrorMessage() async throws {
        let body: JSONValue = [
            "error": "Question type must be choice, noul or score",
            "error_type": "Validation"
        ]
        let (model, _) = try basetenDecisionSetup(body: body, status: 422)
        do {
            _ = try await model.doDecide(basetenDecisionOptions)
            Issue.record("Expected a Baseten validation error.")
        } catch let error as AIError {
            let apiError = try #require(error.apiCallError)
            #expect(apiError.message == "Question type must be choice, noul or score")
            #expect(apiError.statusCode == 422)
            #expect(apiError.url == "https://example.com/v1/systemone")
            #expect(apiError.responseHeaders["x-trace"] == "trace-1")
            #expect(try decodeJSONBody(Data(apiError.responseBody.utf8)) == body)
        }
    }

    // baseten-provider.unit.test.ts
    @Test func routesDecisionsToModelAPIRegardlessOfDedicatedDeployment() async throws {
        let response = jsonResponse(#"{"answers":{"refund":{"type":"noul","noul":0.9}},"usage":{"input_tokens":12,"output_tokens":1}}"#)
        let transport = RecordingTransport(response: response)
        let provider = try BasetenProvider(configuration: .init(
            apiKey: "test-key",
            modelURL: "https://model-123.api.baseten.co/environments/production/sync/v1",
            transport: transport
        ))
        let modelID = "decision-models/baseten-groundhog-latest"
        let model = provider.decisionModel(modelID)
        #expect(model is DecisionBasetenModel)
        #expect(model.providerID == "baseten.decision")
        #expect(provider.supportedCapabilities == [.language, .embedding, .decision])
        let result = try await model.doDecide(.init(
            state: [.text("Please refund me.")],
            questions: ["refund": .boolean()]
        ))
        let request = try #require(await transport.sendRequests().first)
        #expect(request.url.absoluteString == "https://inference.baseten.co/v1/systemone")
        #expect(result.response?.modelID == modelID)
        #expect(result.answers == ["refund": .boolean(probability: 0.9)])
        #expect(result.usage == .init(inputTokens: 12, outputTokens: 1))
    }
}
