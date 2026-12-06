# Provider coverage

Synapse includes the API-provider families described by [OpenMinis](https://openminis.app/) plus configurable local and hosted endpoints. A preset sets a URL and protocol. It does not grant an account, subscription access, or a particular model.

| Provider | Connection |
| --- | --- |
| OpenAI | API key, Chat Completions or Responses. Not a ChatGPT/Codex subscription login. |
| Anthropic | API key, Messages API. Not a Claude subscription login. |
| Google Gemini | Gemini API key, GenerateContent. Not Google Antigravity or Vertex OAuth. |
| xAI | API key, OpenAI-compatible endpoint. |
| Kimi / Moonshot | Moonshot API key. |
| Kimi Code | Official Kimi Code plan key; no cloned device login. |
| OpenRouter | API key or [OpenRouter authorization with PKCE](OAUTH.md). |
| DeepSeek, Qwen/DashScope, Mistral, Groq, SiliconFlow | Provider-issued API key and OpenAI-compatible endpoint. |
| MiniMax | Provider-issued API key and Anthropic-compatible endpoint. |
| Ollama, vLLM, LiteLLM | User-operated endpoint, using its OpenAI-compatible API; keyless loopback HTTP or trusted HTTPS. |
| Custom | Explicit endpoint; OpenAI- or Anthropic-compatible. |
| GitHub Copilot | Connection fields for a trusted, separately provisioned authorized bridge only. No direct consumer subscription sign-in. |
| Google Antigravity | [Official browser app](ANTIGRAVITY.md) only. Not a Synapse model connection; legacy entries are kept but disabled. |

Model listing is best-effort. For gateways that do not expose listing, enter the model ID from the provider's console. The default loopback examples refer to the **iPhone itself**; a server running on another device must use a reachable HTTPS address with a certificate trusted by iOS, even on the same Wi-Fi. HTTP is accepted only for keyless `localhost`, `127.0.0.1`, or `[::1]` endpoints. Provider-issued keys stay separate from account passwords and have their own billing and revocation.
