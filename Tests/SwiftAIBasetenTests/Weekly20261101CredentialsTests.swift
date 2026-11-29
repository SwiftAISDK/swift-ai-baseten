import Foundation
import Testing
import SwiftAIProvider
import SwiftAITransport
@testable import SwiftAIBaseten

private actor WeeklyCredentialSequence {
    private(set) var count = 0
    func next() -> String { count += 1; return "rotating-\(count)" }
}
private actor WeeklyCredentialProbe: AITransport {
    private(set) var requests: [AIHTTPRequest] = []
    struct Sent: Error {}
    func send(_ request: AIHTTPRequest) async throws -> AIHTTPResponse {
        requests.append(request)
        throw Sent()
    }
}

@Suite("Weekly20261101 baseten credentials")
struct Weekly20261101CredentialsTests {
    @Test func resolvesFreshCredentialOnlyWhenRequestIsSent() async throws {
        let sequence = WeeklyCredentialSequence()
        let transport = WeeklyCredentialProbe()
        let provider = try BasetenProvider(configuration: BasetenProviderSettings(apiKeyProvider: { await sequence.next() }, transport: transport))
        let model = try provider.languageModel("deepseek-ai/DeepSeek-V3-0324")
        #expect(await sequence.count == 0)
        for _ in 0..<2 { _ = try? await model.generate(LanguageModelRequest(messages: [.user("Hello")])) }
        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(await sequence.count == 2)
        for (index, request) in requests.enumerated() {
            #expect(request.headers.values.contains(where: { $0.contains("rotating-\(index + 1)") }))
            #expect(!request.headers.values.contains(where: { $0.contains("__swift_ai_credential_") }))
        }
    }

    @Test func decisionsResolveFreshCredentialsAndRejectPreAbortedCalls() async throws {
        let sequence = WeeklyCredentialSequence()
        let response = jsonResponse(#"{"answers":{"refund":{"type":"noul","noul":0.9}}}"#)
        let transport = RecordingTransport(response: response)
        let provider = try BasetenProvider(configuration: .init(apiKeyProvider: { await sequence.next() }, transport: transport))
        let model = provider.decisionModel("decision-models/baseten-groundhog-latest")
        let options = AIDecisionModelV4CallOptions(state: [.text("Please refund me.")], questions: ["refund": .boolean()])
        #expect(await sequence.count == 0)
        _ = try await model.doDecide(options)
        _ = try await model.doDecide(options)

        let controller = AIAbortController()
        controller.abort(reason: "cancelled")
        var aborted = options
        aborted.abortSignal = controller.signal
        await #expect(throws: AIAbortError.self) {
            try await model.doDecide(aborted)
        }

        let requests = await transport.sendRequests()
        #expect(requests.map { $0.headers["authorization"] } == ["Bearer rotating-1", "Bearer rotating-2"])
        #expect(await sequence.count == 2)
    }
}
