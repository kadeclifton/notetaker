import Foundation

/// The API keys file (`.env` in the settings folder, see `AppPaths.envFile`). Murmur writes this
/// template the first time it is opened; `.env.example` in the repository is the same text.
public enum APIKeysFile {
    public static let template = """
    # API keys for Murmur. Murmur reads them from .env in its settings folder (~/.config/murmur,
    # or $MURMUR_HOME if set); Settings → About → Open API Keys opens that file.
    #
    # Leave every key empty to stay fully local and offline: whisper.cpp transcribes, and Ollama or
    # LM Studio on this Mac, when one is running, cleans up, composes, edits and summarizes.

    # Groq and OpenAI: speech-to-text when transcription.engine is "auto", "groq" or "openai", and
    # the language model for cleanup, Compose, Edit and meeting summaries when their provider is
    # "auto", "groq" or "openai".
    GROQ_API_KEY=
    OPENAI_API_KEY=

    # Anthropic: the language model for cleanup, Compose, Edit and meeting summaries when their
    # provider is "auto" or "anthropic". It does not transcribe.
    ANTHROPIC_API_KEY=

    # Only for the "custom" provider (the server in cleanup.baseURL), if it needs a key.
    CLEANUP_API_KEY=

    """
}
