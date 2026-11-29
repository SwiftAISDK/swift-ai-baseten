import Foundation
import SwiftAIProvider
import SwiftAITransport

/// Accepts the published System One model IDs and custom IDs.
public typealias BasetenDecisionModelID = String

/// The native Baseten System One Decision V4 model.
public final class DecisionBasetenModel: AIDecisionModelV4, Sendable {
    public let providerID = "baseten.decision"
    public let modelID: BasetenDecisionModelID
    public let supportedQuestionTypes: [AIDecisionQuestionType] = [.choice, .score, .boolean]
    private let http: AIProviderHTTPClient

    init(modelID: BasetenDecisionModelID, http: AIProviderHTTPClient) {
        self.modelID = modelID
        self.http = http
    }

    public func doDecide(_ options: AIDecisionModelV4CallOptions) async throws -> AIDecisionModelV4Result {
        let body = try basetenDecisionBody(modelID: modelID, options: options)
        try options.abortSignal?.throwIfAborted()
        try Task.checkCancellation()
        let request = try http.request(
            path: "/systemone",
            modelID: modelID,
            body: body,
            headers: options.headers,
            abortSignal: options.abortSignal
        )
        let response = try await http.transport.send(request)
        try options.abortSignal?.throwIfAborted()
        try Task.checkCancellation()

        func apiError(message: String?, retryable: Bool? = nil) -> AIError {
            var error = AIAPICallError(
                provider: providerID,
                url: request.url.absoluteString,
                requestBody: body,
                statusCode: response.statusCode,
                responseHeaders: response.headers,
                responseBody: response.bodyText,
                isRetryable: retryable
            )
            error.message = message
            return .apiCall(error)
        }

        guard (200..<300).contains(response.statusCode) else {
            let envelope = (try? response.jsonValue())?["error"]
            throw apiError(message: envelope?.stringValue ?? envelope?["message"]?.stringValue)
        }
        let raw: JSONValue
        let decoded: BasetenDecisionResponse
        do {
            raw = try response.jsonValue()
            decoded = try JSONDecoder().decode(BasetenDecisionResponse.self, from: response.body)
        } catch {
            throw apiError(message: "Invalid Baseten decision response.", retryable: false)
        }
        guard Set(decoded.answers.keys) == Set(options.questions.keys) else {
            throw AIError.invalidResponse(
                provider: providerID,
                message: "Baseten must return exactly one answer for every question."
            )
        }
        return .init(
            answers: decoded.answers.mapValues(\.value),
            usage: decoded.usage?.tokens,
            warnings: basetenDecisionWarnings(options),
            providerMetadata: ["baseten": decoded.metadata],
            response: .init(modelID: decoded.model ?? modelID, headers: response.headers, body: raw)
        )
    }
}

private func basetenDecisionWarnings(_ options: AIDecisionModelV4CallOptions) -> [AIWarning] {
    var warnings: [AIWarning] = []
    if options.maxOutputTokens != nil {
        warnings.append(.init(type: "unsupported", feature: "maxOutputTokens"))
    }
    if options.reasoning != nil {
        warnings.append(.init(type: "unsupported", feature: "reasoning"))
    }
    if let providerOptions = options.providerOptions["baseten"]?.objectValue {
        warnings += providerOptions.keys.sorted().map {
            .init(type: "unsupported", feature: "providerOptions.baseten.\($0)")
        }
    }
    return warnings
}
