#!/usr/bin/env python3
"""Ask with the model that a provider serves today, while saved results keep their keys."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
settings = (ROOT / "ivLyrics-IOS/AppSettings.swift").read_text()
repository = (ROOT / "ivLyrics-IOS/AiLyricsRepository.swift").read_text()


def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first + len(start))]


fixture = r'''
import Foundation
extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
enum PerplexityAgentAPI { static let defaultModel = "perplexity/sonar" }
enum PaxsenixAIProvider { static let baseURL = "https://api.paxsenix.org/v1"; static let dashboardURL = "" }
struct AppSettings {
// PROVIDERS
    struct Snapshot {
        var provider: Provider, baseUrl: String, model: String
        var maxTokens = 4096, temperature = 1.5
// REQUEST_MODEL
    }
}
struct Repository {
// BODIES
}
@main struct Checks {
    static var count = 0
    static func check(_ value: Bool, _ message: String) { if !value { fatalError(message) }; count += 1 }
    static func snapshot(_ id: String, _ model: String? = nil, _ baseUrl: String? = nil) -> AppSettings.Snapshot {
        let provider = AppSettings.providers.first { $0.id == id }!
        return .init(provider: provider, baseUrl: baseUrl ?? provider.defaultBaseUrl, model: model ?? provider.defaultModel)
    }
    static func main() {
        // These names are part of the keys of every cached translation, whichever provider wrote it.
        check(AppSettings.providers.map(\.defaultModel) == [
            "gemini-2.5-flash", "gpt-4o-mini", "claude-sonnet-4-20250514", "anthropic/claude-3.5-sonnet",
            "llama-3.3-70b-versatile", "perplexity/sonar", "openai", "", ""
        ], "A saved default keeps its name")

        let asked = ["gemini": "gemini-3.5-flash-lite", "chatgpt": "gpt-6-luna", "claude": "claude-sonnet-5-6",
                     "openrouter": "~anthropic/claude-sonnet-latest", "groq": "openai/gpt-oss-120b",
                     "perplexity": "perplexity/sonar", "pollinations": "openai", "paxsenix": ""]
        for (id, model) in asked {
            let provider = snapshot(id).provider
            for address in [provider.defaultBaseUrl, provider.defaultBaseUrl + "/", ""] {
                check(snapshot(id, nil, address).requestModel == model && snapshot(id, nil, address).usesDefaultModel, "\(id) asks for \(model)")
            }
            guard !provider.successor.isEmpty else { continue }
            let elsewhere = snapshot(id, nil, "https://proxy.test/v1")
            check(elsewhere.requestModel == provider.defaultModel && !elsewhere.usesDefaultModel, "Another server may still serve \(provider.defaultModel)")
            let chosen = snapshot(id, "chosen-model")
            check(chosen.requestModel == "chosen-model" && !chosen.usesDefaultModel, "A chosen model is asked as it is")
        }

        let repository = Repository()
        let claude = repository.claudeBody(prompt: "fixture", settings: snapshot("claude"))
        check(claude["model"] as? String == "claude-sonnet-5-6" && claude["temperature"] == nil && claude["max_tokens"] as? Int == 4096
              && (claude["output_config"] as? [String: String]) == ["effort": "low"], "Claude default")
        let haiku = repository.claudeBody(prompt: "fixture", settings: snapshot("claude", "claude-haiku-4-5-20251001"))
        check(haiku["temperature"] as? Double == 1 && haiku["output_config"] == nil, "Claude 4.5 takes a temperature up to 1")
        for model in ["claude-3-5-sonnet-20241022", "claude-3-haiku-20240307", "claude-sonnet-4-20250514", "claude-opus-4-1-20250805",
                      "claude-sonnet-4-5", "claude-opus-4-6", "anthropic/claude-sonnet-4.6"] {
            check(Repository.claudeTakesTemperature(model), "\(model) takes a temperature")
        }
        for model in ["claude-opus-4-7", "claude-opus-4-8", "claude-sonnet-5", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-fable-5-2", "my-model"] {
            check(!Repository.claudeTakesTemperature(model), "\(model) rejects a temperature")
        }
        for id in ["chatgpt", "openrouter", "groq"] {
            let body = repository.openAiCompatibleBody(prompt: "fixture", settings: snapshot(id))
            check(body["model"] as? String == asked[id] && body["reasoning_effort"] as? String == "low", "\(id) default")
            check(repository.openAiCompatibleBody(prompt: "fixture", settings: snapshot(id, "chosen-model"))["reasoning_effort"] == nil,
                  "\(id) leaves a chosen model alone")
            check(repository.openAiCompatibleBody(prompt: "fixture", settings: snapshot(id), model: "search-model")["reasoning_effort"] == nil,
                  "\(id) leaves a fixed request model alone")
        }
        check(repository.openAiCompatibleBody(prompt: "fixture", settings: snapshot("chatgpt"))["temperature"] == nil, "GPT-6 rejects a temperature")
        check(repository.openAiCompatibleBody(prompt: "fixture", settings: snapshot("pollinations"))["reasoning_effort"] == nil, "Pollinations unchanged")
        print("Default model regression: \(count) checks passed")
    }
}
'''
providers = section(settings, "    static let providers: [Provider] = [", "    /// On-device translation.")
provider = section(settings, "    struct Provider: ", "    struct AIProviderProfile: ")
request_model = section(settings, "        /// model as the provider knows it today.", "        /// Whether this provider can write")
bodies = (section(repository, "    private func claudeBody(prompt: String, settings: AppSettings.Snapshot) ", "    private func claudeHeaders(")
          + section(repository, "    private func openAiCompatibleBody(", "    private func openAiResponsesBody(")
          + section(repository, "    private func tokenField(", "    private func researchTokenField(")
          + section(repository, "    /// OpenAI reasoning models", "    /// Reads which parameters")).replace("private func", "func")
source = (fixture.replace("// PROVIDERS", providers + provider).replace("// REQUEST_MODEL", request_model).replace("// BODIES", bodies))
with tempfile.TemporaryDirectory(prefix="ivlyrics-default-models-") as directory:
    path = Path(directory) / "Checks.swift"
    path.write_text(source)
    binary = Path(directory) / "checks"
    subprocess.run(["swiftc", "-parse-as-library", str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
