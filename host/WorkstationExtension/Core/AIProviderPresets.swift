import EditRunKit
import Foundation

/// One-tap OpenAI-compatible endpoints, plugged into Appwright's existing
/// custom-server machinery (`CustomEndpointDraft` -> Keychain-stored key via
/// `KeychainKeyStore.custom`; screenshots already gated by `supportsImages` in
/// `OpenAIChatRequest`). Nothing here stores a key itself.
///
/// OpenRouter also exists as a built-in provider row in Settings; its preset
/// below is offered so `:free` models are one tap away in the custom form.
struct AIProviderPreset: Identifiable {
    let name: String
    /// Prefills the endpoint's name/URL in the custom-server form. The picker's
    /// blank model ID is intentional: the user pastes/types the exact model ID
    /// (and API key) for their account.
    let draft: CustomEndpointDraft

    var id: String { name }

    init(_ draft: CustomEndpointDraft) {
        name = draft.name
        self.draft = draft
    }
}

enum AIProviderPresets {
    static let all: [AIProviderPreset] = [
        // OpenCode Go: the user's OpenCode Console personal API key. `supportsImages`
        // stays off by default so screenshot payloads are stripped by the existing
        // path unless the user enables it for a vision-capable model (and the
        // gateway accepts it).
        AIProviderPreset(CustomEndpointDraft(
            name: "OpenCode Go",
            url: "https://opencode.ai/zen/go/v1",
            format: .openAIChat,
            supportsImages: false)),
        // OpenRouter: built-in provider row also exists; :free model IDs
        // (e.g. "<vendor>/<model>:free") need no paid balance.
        AIProviderPreset(CustomEndpointDraft(
            name: "OpenRouter (:free)",
            url: "https://openrouter.ai/api/v1",
            format: .openAIChat,
            supportsImages: false)),
        // Google AI Studio: free-tier key, no credit card. Gemini models are
        // multimodal, so image payloads are kept.
        AIProviderPreset(CustomEndpointDraft(
            name: "Gemini (Google AI Studio)",
            url: "https://generativelanguage.googleapis.com/v1beta/openai",
            format: .openAIChat,
            supportsImages: true)),
        // Groq: free-tier key; open-weight models are text-only here.
        AIProviderPreset(CustomEndpointDraft(
            name: "Groq",
            url: "https://api.groq.com/openai/v1",
            format: .openAIChat,
            supportsImages: false)),
    ]
}
