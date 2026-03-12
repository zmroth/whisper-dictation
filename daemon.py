import asyncio
import time
import logging
from pathlib import Path
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
import uvicorn

from config import settings
from reformatter import reformat_dictation
from context_loader import load_project_context
from clipboard import copy_to_clipboard

logging.basicConfig(level=getattr(logging, settings.LOG_LEVEL))
logger = logging.getLogger(__name__)

whisper_model = None


@asynccontextmanager
async def lifespan(app: FastAPI):
    global whisper_model
    from faster_whisper import WhisperModel

    logger.info(f"Loading Whisper model '{settings.WHISPER_MODEL}' on CUDA...")
    start = time.time()
    whisper_model = WhisperModel(
        settings.WHISPER_MODEL,
        device="cuda",
        compute_type="float16",
    )
    elapsed = time.time() - start
    logger.info(f"Whisper model loaded in {elapsed:.1f}s")
    yield
    del whisper_model
    logger.info("Whisper model unloaded")


app = FastAPI(lifespan=lifespan)


class TranscribeRequest(BaseModel):
    wav_path: str


class ReformatRequest(BaseModel):
    raw_text: str
    cwd: str = ""


@app.post("/transcribe")
async def transcribe(req: TranscribeRequest):
    wav_path = Path(req.wav_path)

    if not wav_path.exists():
        raise HTTPException(status_code=400, detail=f"WAV file not found: {req.wav_path}")

    if wav_path.stat().st_size < 100:
        raise HTTPException(status_code=400, detail="WAV file too small — recording may have failed")

    logger.info(f"Transcribing: {wav_path}")
    start = time.time()
    raw_text = await asyncio.to_thread(_transcribe_audio, str(wav_path))
    logger.info(f"Transcription done in {time.time() - start:.1f}s: {raw_text[:100]}...")

    if not raw_text.strip():
        raise HTTPException(status_code=400, detail="Whisper returned empty transcription")

    from fastapi.responses import PlainTextResponse
    return PlainTextResponse(raw_text)


@app.post("/reformat")
async def reformat(req: ReformatRequest):
    cwd = req.cwd
    if not cwd:
        try:
            cwd = Path("/tmp/.dictation_cwd").read_text().strip()
        except (OSError, FileNotFoundError):
            pass

    context = ""
    if cwd:
        context = await asyncio.to_thread(load_project_context, cwd)
        if context:
            logger.info(f"Loaded context from {cwd} ({len(context)} chars)")

    logger.info("Reformatting via claude...")
    start = time.time()
    reformatted = await reformat_dictation(req.raw_text, context)
    logger.info(f"Reformatting done in {time.time() - start:.1f}s")

    success = await asyncio.to_thread(copy_to_clipboard, reformatted)
    if not success:
        raise HTTPException(status_code=500, detail="Failed to copy to clipboard")
    logger.info("Copied to clipboard")
    return {"status": "ok"}


@app.get("/health")
async def health():
    return {
        "status": "ok",
        "model_loaded": whisper_model is not None,
        "whisper_model": settings.WHISPER_MODEL,
    }


def _transcribe_audio(wav_path: str) -> str:
    segments, _info = whisper_model.transcribe(
        wav_path,
        beam_size=5,
        language="en",
        vad_filter=True,
        vad_parameters=dict(min_silence_duration_ms=500),
    )
    return " ".join(seg.text.strip() for seg in segments)


if __name__ == "__main__":
    uvicorn.run(
        "daemon:app",
        host="127.0.0.1",
        port=settings.DICTATION_PORT,
        log_level=settings.LOG_LEVEL.lower(),
    )
