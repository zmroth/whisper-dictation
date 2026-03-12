import os
from pathlib import Path
from dotenv import load_dotenv

_env_path = Path(__file__).parent / ".env"
load_dotenv(_env_path)


class Settings:
    OPENROUTER_API_KEY: str = os.getenv("OPENROUTER_API_KEY", "")
    DICTATION_MODEL: str = os.getenv("DICTATION_MODEL", "anthropic/claude-sonnet-4-6")
    WHISPER_MODEL: str = os.getenv("WHISPER_MODEL", "large-v3")
    DICTATION_PORT: int = int(os.getenv("DICTATION_PORT", "7239"))
    LOG_LEVEL: str = os.getenv("LOG_LEVEL", "INFO")
    REFORMATTER_BACKEND: str = os.getenv("REFORMATTER_BACKEND", "openrouter")  # "openrouter" or "claude-cli"
    CLAUDE_CLI_PATH: str = os.getenv("CLAUDE_CLI_PATH", "claude")
    CLAUDE_CLI_MODEL: str = os.getenv("CLAUDE_CLI_MODEL", "haiku")


settings = Settings()
