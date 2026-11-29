import Foundation
import SwiftAIBaseten
import SwiftAIProvider
import SwiftAITransport
import Testing

// @ai-sdk/baseten 2.1.76, baseten-embedding-model.test.ts
@Suite("Baseten upstream HTTP embedding")
struct BasetenEmbeddingUpstreamTests {
    private let syncURL = "https://model-123.api.baseten.co/environments/production/sync"
    private let values = ["sunny day at the beach", "rainy day in the city"]
    private let response = #"{"object":"list","data":[{"object":"embedding","index":0,"embedding":[0.1,0.2,0.3]},{"object":"embedding","index":1,"embedding":[0.4,0.5,0.6]}],"model":"not-required","usage":{"prompt_tokens":8,"total_tokens":8}}"#

    @Test(arguments: [false, true])
    func sendsDefaultHTTPEmbeddingRequestAndMapsResponse(_ versionedURL: Bool) async throws {
        let transport = RecordingTransport(response: jsonResponse(response))
        let provider = try BasetenProvider(configuration: .init(
            apiKey: "test-api-key",
            modelURL: versionedURL ? "\(syncURL)/v1" : syncURL,
            transport: transport
        ))
        let model = try provider.embeddingModel()
        let result = try await model.embed(.init(values: values))

        #expect(model is BasetenEmbeddingModel)
        #expect(model.providerID == "baseten.embedding")
        #expect(model.maxEmbeddingsPerCall == 128)
        #expect(result.embeddings == [[0.1, 0.2, 0.3], [0.4, 0.5, 0.6]])
        #expect(result.usage?.inputTokens == 8)
        #expect(result.usage?.totalTokens == 8)
        let request = try #require(await transport.sendRequests().first)
        #expect(request.url.absoluteString == "\(syncURL)/v1/embeddings")
        #expect(request.headers["authorization"] == "Bearer test-api-key")
        let body = try decodeJSONBody(try #require(request.body))
        let expected: JSONValue = [
            "input": .array(values),
            "model": "embeddings",
            "encoding_format": "float"
        ]
        #expect(body == expected)
    }

    @Test func exposesRealResponseHeaders() async throws {
        let transport = RecordingTransport(response: jsonResponse(response, headers: ["x-request-id": "abc123"]))
        let provider = try BasetenProvider(configuration: .init(apiKey: "test-api-key", modelURL: syncURL, transport: transport))
        let result = try await provider.embeddingModel().embed(.init(values: values))
        #expect(result.responseMetadata.headers["x-request-id"] == "abc123")
    }

    enum ErrorEnvelope: CaseIterable {
        case string, object

        var status: Int {
            switch self {
            case .string: 403
            case .object: 404
            }
        }

        var message: String {
            switch self {
            case .string: "please check the api-key you provided"
            case .object: "The model `not-a-real-model` does not exist."
            }
        }

        var body: JSONValue {
            switch self {
            case .string: ["error": .string(message)]
            case .object: ["error": ["code": 404, "message": .string(message), "param": "model", "type": "NotFoundError"]]
            }
        }
    }

    @Test(arguments: ErrorEnvelope.allCases)
    func surfacesBothErrorEnvelopes(_ error: ErrorEnvelope) async throws {
        let transport = RecordingTransport(response: .init(
            statusCode: error.status,
            headers: ["content-type": "application/json"],
            body: try encodeJSONBody(error.body)
        ))
        let provider = try BasetenProvider(configuration: .init(apiKey: "test-api-key", modelURL: syncURL, transport: transport))
        do {
            _ = try await provider.embeddingModel().embed(.init(values: values))
            Issue.record("Expected an embedding API error.")
        } catch let apiCall as AIError {
            let details = try #require(apiCall.apiCallError)
            #expect(details.statusCode == error.status)
            #expect(details.description.contains(error.message))
        }
    }
}
