import Foundation
import SwiftAIProvider
import SwiftAITransport
import SwiftAIOpenAICompatible
import SwiftAIProviderUtilities

public struct BasetenProviderSettings: Sendable {
    public var apiKey: String?
    /// Supplies a fresh API key immediately before each authenticated request.
    public var apiKeyProvider: (@Sendable () async throws -> String)?
    public var baseURL: String?
    public var headers: [String: String]
    public var queryParams: [String: String]
    public var includeUsage: Bool
    public var supportsStructuredOutputs: Bool
    public var supportsMultiPartToolContent: Bool
    public var maxEmbeddingsPerCall: Int?
    public var transformRequestBody: (@Sendable ([String: JSONValue]) -> [String: JSONValue])?
    public var transformRequestBodyWithWarnings: (@Sendable ([String: JSONValue], inout [AIWarning]) -> [String: JSONValue])?
    public var modelURL: String?
    public var transport: any AITransport

    public init(apiKey: String? = nil, apiKeyProvider: (@Sendable () async throws -> String)? = nil, baseURL: String? = nil, modelURL: String? = nil, headers: [String: String] = [:],
                queryParams: [String: String] = [:], transport: any AITransport = URLSessionTransport.shared,
                includeUsage: Bool = false, supportsStructuredOutputs: Bool = false, supportsMultiPartToolContent: Bool = false, maxEmbeddingsPerCall: Int? = nil, transformRequestBody: (@Sendable ([String: JSONValue]) -> [String: JSONValue])? = nil, transformRequestBodyWithWarnings: (@Sendable ([String: JSONValue], inout [AIWarning]) -> [String: JSONValue])? = nil) {
        self.apiKey = apiKey; self.apiKeyProvider = apiKeyProvider; self.baseURL = baseURL; self.headers = headers
        self.queryParams = queryParams; self.transport = transport
        self.includeUsage = includeUsage; self.supportsStructuredOutputs = supportsStructuredOutputs; self.supportsMultiPartToolContent = supportsMultiPartToolContent; self.maxEmbeddingsPerCall = maxEmbeddingsPerCall; self.transformRequestBody = transformRequestBody; self.transformRequestBodyWithWarnings = transformRequestBodyWithWarnings; self.modelURL = modelURL.map(withoutTrailingSlash)
    }
}

public final class BasetenProvider: AIProvider, AIDecisionProvider, Sendable {
    public let providerID = "baseten"
    public let supportedCapabilities: Set<ModelCapability> = [.language, .embedding, .decision]
    private let queryParams: [String: String]
    private let config: BasetenModelConfiguration

    public init(configuration: BasetenProviderSettings = .init()) throws {
        var resolvedSettings = configuration
        if let supplier = resolvedSettings.apiKeyProvider {
            let credential = AIAsyncCredential(supplier)
            resolvedSettings.apiKey = credential.placeholder
            resolvedSettings.transport = credential.resolvingTransport(resolvedSettings.transport)
        }
        let configuration = resolvedSettings
        queryParams = configuration.queryParams
        let names = ["BASETEN_API_KEY"]
        guard let key = configuration.apiKey ?? environmentValue(names) else {
            throw AIError.missingAPIKey(provider: "baseten", environmentVariables: names)
        }
        var headers = normalizeHeaders(configuration.headers)
        headers["authorization"] = headers["authorization"] ?? "Bearer \(key)"
        headers = withUserAgentSuffix(headers, "ai-sdk-baseten/2.1.81")
        let baseURL = withoutTrailingSlash(configuration.baseURL ?? "https://inference.baseten.co/v1")
        let http = AIProviderHTTPClient(providerID: "baseten", headers: headers, transport: configuration.transport,
            url: { _, path in try providerURL("\(baseURL)\(path)", queryParams: configuration.queryParams) })
        config = BasetenModelConfiguration(http: http, baseURL: baseURL ,includeUsage: configuration.includeUsage, supportsStructuredOutputs: configuration.supportsStructuredOutputs, supportsMultiPartToolContent: configuration.supportsMultiPartToolContent, maxEmbeddingsPerCall: configuration.maxEmbeddingsPerCall, transformRequestBody: configuration.transformRequestBody, transformRequestBodyWithWarnings: configuration.transformRequestBodyWithWarnings, modelURL: configuration.modelURL)
    }

    public func languageModel(_ modelID: String) throws -> any LanguageModel {
        OpenAICompatibleChatModel(modelID: modelID, config: try compatibleConfiguration(surface: "chat"))
    }

    public func embeddingModel(_ modelID: String) throws -> any EmbeddingModel {
        guard let baseURL = basetenEmbeddingBaseURL(modelURL: config.modelURL) else {
            throw basetenEmbeddingConfigurationError(modelURL: config.modelURL)
        }
        var embeddingConfig = config.withProviderID("baseten.embedding")
        embeddingConfig.baseURL = baseURL
        let queryParams = self.queryParams
        embeddingConfig.http.url = { _, path in try providerURL("\(baseURL)\(path)", queryParams: queryParams) }
        return BasetenEmbeddingModel(modelID: modelID, config: embeddingConfig)
    }

    /// Uses the Model APIs System One endpoint, independent of any dedicated deployment.
    public func decisionModel(_ modelID: BasetenDecisionModelID) -> any AIDecisionModelV4 {
        DecisionBasetenModel(modelID: modelID, http: config.withProviderID("baseten.decision").http)
    }

    public func imageModel(_ modelID: String) throws -> any ImageModel {
        throw AIError.unsupportedModel(provider: providerID, capability: .image, modelID: modelID)
    }

    public func transcriptionModel(_ modelID: String) throws -> any TranscriptionModel {
        throw AIError.unsupportedModel(provider: providerID, capability: .transcription, modelID: modelID)
    }

    public func speechModel(_ modelID: String) throws -> any SpeechModel {
        throw AIError.unsupportedModel(provider: providerID, capability: .speech, modelID: modelID)
    }

    public func videoModel(_ modelID: String) throws -> any VideoModel {
        throw AIError.unsupportedModel(provider: providerID, capability: .video, modelID: modelID)
    }

    public func rerankingModel(_ modelID: String) throws -> any RerankingModel {
        throw AIError.unsupportedModel(provider: providerID, capability: .reranking, modelID: modelID)
    }

    private func compatibleConfiguration(surface: String) throws -> OpenAICompatibleModelConfiguration {
        var http = config.http
        http.providerID = "baseten.\(surface)"
        let dedicatedBaseURL = try basetenChatBaseURL(modelURL: config.modelURL)
        if let baseURL = dedicatedBaseURL {
            let queryParams = self.queryParams
            http.url = { _, path in try providerURL("\(baseURL)\(path)", queryParams: queryParams) }
        }
        var wire = OpenAICompatibleModelConfiguration(http: http, baseURL: config.baseURL)
        wire.usesGenericOpenAICompatibleProviderOptions = true
        // Upstream returns empty content (no error) when a choice carries no text.
        wire.allowsEmptyTextResponse = true
        wire.includeUsage = config.includeUsage
        wire.supportsStructuredOutputs = config.supportsStructuredOutputs
        wire.supportsMultiPartToolContent = config.supportsMultiPartToolContent
        wire.maxEmbeddingsPerCall = config.maxEmbeddingsPerCall
        wire.transformRequestBody = config.transformRequestBody
        wire.transformRequestBodyWithWarnings = config.transformRequestBodyWithWarnings
        // Upstream applies the Model APIs body transform whenever the request is not
        // routed to a dedicated /sync/v1 deployment (including a plain /sync modelURL).
        if dedicatedBaseURL == nil {
            let transform = wire.transformRequestBodyWithWarnings
            wire.transformRequestBodyWithWarnings = { body, warnings in
                let adjusted = basetenTransformJSONReasoning(body, warnings: &warnings)
                return transform?(adjusted, &warnings) ?? adjusted
            }
        }
        wire.supportsStructuredOutputs = true
        wire.includeUsage = true
        return wire
    }

    public func languageModel() throws -> any LanguageModel { try languageModel(basetenDefaultChatModelID(modelURL: config.modelURL)) }
    public func chatModel() throws -> any LanguageModel { try languageModel() }
    public func embeddingModel() throws -> any EmbeddingModel { try embeddingModel("embeddings") }
    public func textEmbeddingModel() throws -> any EmbeddingModel { try embeddingModel() }

    public func chatModel(_ modelID: String) throws -> any LanguageModel { try languageModel(modelID) }
}

func basetenTransformJSONReasoning(_ body: [String: JSONValue], warnings: inout [AIWarning]) -> [String: JSONValue] {
    guard body["model"]?.stringValue == "deepseek-ai/DeepSeek-V4-Pro-0813",
          body["reasoning_effort"]?.stringValue != "none",
          let format = body["response_format"],
          ["json_schema", "json_object"].contains(format["type"]?.stringValue ?? "") else { return body }
    var output = body
    output.removeValue(forKey: "response_format")
    let instructions = injectJSONInstruction(into: [], schema: format["json_schema"]?["schema"], instruction: .init())
    output["messages"] = .array(instructions.map { ["role": "system", "content": .string($0.combinedText)] } + (body["messages"]?.arrayValue ?? []))
    warnings.append(.init(type: "compatibility", feature: "responseFormat", message: "JSON instructions are injected into the system message and response_format is omitted because Baseten DeepSeek V4 Pro 0813 returns JSON as reasoning when JSON mode and reasoning are combined. The response is not constrained by the server."))
    return output
}

public extension AIProviders {
    static func baseten(configuration: BasetenProviderSettings) throws -> BasetenProvider {
        try BasetenProvider(configuration: configuration)
    }
}

public struct BasetenModelConfiguration: AIProviderHTTPConfiguration {
    public var http: AIProviderHTTPClient
    public var baseURL: String
    public var includeUsage: Bool
    public var supportsStructuredOutputs: Bool
    public var supportsMultiPartToolContent: Bool
    public var maxEmbeddingsPerCall: Int?
    public var transformRequestBody: (@Sendable ([String: JSONValue]) -> [String: JSONValue])?
    public var transformRequestBodyWithWarnings: (@Sendable ([String: JSONValue], inout [AIWarning]) -> [String: JSONValue])?
    public var modelURL: String?
    public init(http: AIProviderHTTPClient, baseURL: String ,includeUsage: Bool = false, supportsStructuredOutputs: Bool = false, supportsMultiPartToolContent: Bool = false, maxEmbeddingsPerCall: Int? = nil, transformRequestBody: (@Sendable ([String: JSONValue]) -> [String: JSONValue])? = nil, transformRequestBodyWithWarnings: (@Sendable ([String: JSONValue], inout [AIWarning]) -> [String: JSONValue])? = nil, modelURL: String? = nil) {
        self.http = http; self.baseURL = withoutTrailingSlash(baseURL)
        self.includeUsage = includeUsage
        self.supportsStructuredOutputs = supportsStructuredOutputs
        self.supportsMultiPartToolContent = supportsMultiPartToolContent
        self.maxEmbeddingsPerCall = maxEmbeddingsPerCall
        self.transformRequestBody = transformRequestBody
        self.transformRequestBodyWithWarnings = transformRequestBodyWithWarnings
        self.modelURL = modelURL.map(withoutTrailingSlash)
    }
}

public extension BasetenModelConfiguration {
    func httpStatusError(_ response: AIHTTPResponse) -> AIError {
        openAICompatibleHTTPStatusError(provider: providerID, response: response)
    }
}
