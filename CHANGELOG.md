# Changelog

## 1.3.0

- Adds Choice, Score and Boolean decisions from Baseten's Model APIs /systemone with text, structured JSON and inline or remote images. Preserves decision probabilities, confidence, legends, optional token counts and response metadata, and reports the validation message and raw API response separately. Chat and embedding selectors and dedicated routing remain compatible. Reviewed npm @ai-sdk/baseten 2.1.73 to 2.1.76. Offline validation passed with 56 owning packages, 3839 reported owning tests, 1761 compatibility tests and 55 tooling tests. The source audit records matching-release changes and retained coverage gaps. Paid provider calls were skipped.
  Compatibility: Additive AIDecisionProvider conformance, decisionModel(_:), DecisionBasetenModel and BasetenDecisionModelID. Existing Baseten chat and embedding APIs stay source-compatible. Keeps direct Core and OpenAI-Compatible ranges from 1.2.0. Actual OpenAI-Compatible 1.2.0 requires Core 1.3.0 or later, so Core 1.3.0 is the effective minimum.
