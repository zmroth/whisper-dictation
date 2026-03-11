from pathlib import Path
from typing import Optional
import logging

logger = logging.getLogger(__name__)

CONTEXT_FILES = [
    "CLAUDE.md",
    "README.md",
    "package.json",
    "pyproject.toml",
    "Cargo.toml",
]

MAX_CONTEXT_LENGTH = 2000


def load_project_context(cwd: str) -> str:
    """Extract project context from files found by walking up from CWD."""
    cwd_path = Path(cwd)
    if not cwd_path.exists():
        return ""

    project_root = _find_project_root(cwd_path)
    if not project_root:
        return ""

    context_parts = []
    for filename in CONTEXT_FILES:
        filepath = project_root / filename
        if filepath.exists():
            content = _read_truncated(filepath)
            if content:
                context_parts.append(f"[{filename}]\n{content}")

    if not context_parts:
        return ""

    combined = "\n\n".join(context_parts)
    if len(combined) > MAX_CONTEXT_LENGTH:
        combined = combined[:MAX_CONTEXT_LENGTH] + "\n...(truncated)"
    return combined


def _find_project_root(path: Path) -> Optional[Path]:
    """Walk up from path to find nearest directory containing a context file."""
    current = path
    home = Path.home()

    while current != current.parent and current != home:
        for filename in CONTEXT_FILES:
            if (current / filename).exists():
                return current
        current = current.parent

    # Check home directory itself
    for filename in CONTEXT_FILES:
        if (home / filename).exists():
            return home

    return None


def _read_truncated(filepath: Path, max_chars: int = 2000) -> str:
    """Read a file, truncating to max_chars."""
    try:
        text = filepath.read_text(encoding="utf-8", errors="replace")
        if len(text) > max_chars:
            return text[:max_chars] + "\n...(truncated)"
        return text
    except (OSError, PermissionError):
        return ""
