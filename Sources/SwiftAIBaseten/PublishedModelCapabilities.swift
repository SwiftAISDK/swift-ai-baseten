import SwiftAIProvider

/// Endpoint metadata from the published npm model catalog. No credentials are required.
public func basetenModelCapabilities(_ modelID: String) -> AIModelCapabilityDescription? {
    publishedModelCatalog.description(for: modelID)
}

// Source: @ai-sdk/baseten@2.1.81 published model capability lookup.
private let publishedModelCatalog = try! AIModelCapabilityCatalog(
    provider: "baseten",
    groupsJSON: #"""
    [
      {
        "endpoints": {
          "chat": {
            "capabilities": {
              "inputs": {
                "audio": "unknown",
                "image": "unknown"
              },
              "objectGeneration": "unknown",
              "reasoning": {
                "support": "unknown"
              },
              "sampling": {
                "logprobs": "unknown",
                "temperature": "unknown",
                "topP": "unknown"
              },
              "structuredOutput": {
                "jsonSchema": true
              },
              "tools": {
                "streaming": "unknown",
                "usage": "unknown"
              }
            },
            "operation": "language",
            "providerOptions": {
              "echo": {
                "description": "Echo back the prompt in addition to the completion.",
                "support": "unknown"
              },
              "logitBias": {
                "description": "Modify the likelihood of specified tokens appearing in the completion.\n\nAccepts a JSON object that maps tokens (specified by their token ID in\nthe GPT tokenizer) to an associated bias value from -100 to 100.",
                "support": "unknown"
              },
              "reasoningEffort": {
                "description": "Reasoning effort for reasoning models. Defaults to `medium`.\n\nSet to `null` to send `\"reasoning_effort\": null`, for providers that treat\nan explicit `null` differently from an omitted field.",
                "support": "unknown"
              },
              "strictJsonSchema": {
                "description": "Whether to use strict JSON schema validation.\nWhen true, the model uses constrained decoding to guarantee schema compliance.\nOnly used when the provider supports structured outputs and a schema is provided.",
                "support": "unknown"
              },
              "suffix": {
                "description": "The suffix that comes after a completion of inserted text.",
                "support": "unknown"
              },
              "textVerbosity": {
                "description": "Controls the verbosity of the generated text. Defaults to `medium`.",
                "support": "unknown"
              },
              "user": {
                "description": "A unique identifier representing your end-user, which can help providers to\nmonitor and detect abuse.",
                "support": "unknown"
              }
            }
          }
        },
        "modelIDs": [
          "Qwen/Qwen3-235B-A22B-Instruct-2507",
          "Qwen/Qwen3-Coder-480B-A35B-Instruct",
          "deepseek-ai/DeepSeek-R1-0528",
          "deepseek-ai/DeepSeek-V3-0324",
          "deepseek-ai/DeepSeek-V3.1",
          "moonshotai/Kimi-K2-Instruct-0905",
          "moonshotai/Kimi-K2-Thinking",
          "openai/gpt-oss-120b",
          "zai-org/GLM-4.6",
          "zai-org/GLM-4.7"
        ]
      },
      {
        "endpoints": {
          "decision": {
            "capabilities": {
              "inputs": {
                "image": true
              },
              "maxChoiceOptions": 255,
              "maxImages": 16,
              "maxOptions": 512,
              "maxOutputTokens": false,
              "maxScoreLevels": 10,
              "minChoiceOptions": 1,
              "minScoreLevels": 1,
              "questionTypes": {
                "boolean": true,
                "box": false,
                "choice": true,
                "score": true
              },
              "reasoning": false,
              "supportedQuestionTypes": [
                "choice",
                "score",
                "boolean"
              ]
            },
            "operation": "decision"
          }
        },
        "modelIDs": [
          "decision-models/baseten-bison-latest",
          "decision-models/baseten-elephant-9b-latest",
          "decision-models/baseten-groundhog-latest",
          "decision-models/baseten-joey-2b-latest",
          "decision-models/baseten-mammoth-27b-latest"
        ]
      }
    ]
    """#
)
