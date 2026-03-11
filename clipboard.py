import subprocess
import logging

logger = logging.getLogger(__name__)

CLIP_EXE = "/mnt/c/WINDOWS/system32/clip.exe"


def copy_to_clipboard(text: str) -> bool:
    """Copy text to Windows clipboard via clip.exe with UTF-16LE BOM for Unicode support."""
    try:
        encoded = b"\xff\xfe" + text.encode("utf-16-le")
        result = subprocess.run(
            [CLIP_EXE],
            input=encoded,
            timeout=5,
            capture_output=True,
        )
        if result.returncode != 0:
            logger.error(f"clip.exe failed with return code {result.returncode}")
            return False
        return True
    except subprocess.TimeoutExpired:
        logger.error("clip.exe timed out")
        return False
    except Exception as e:
        logger.error(f"Clipboard error: {e}")
        return False
