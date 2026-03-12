import asyncio
import logging
import httpx
from config import settings

logger = logging.getLogger(__name__)

SYSTEM_PROMPT = """\
You are a dictation-to-prompt reformatter. You take raw, unedited voice transcriptions — sloppy, with filler words, false starts, and verbal tics — and produce a clean prompt ready to paste into Claude Code.

## Rules

1. **Stay faithful to intent.** Do not add ideas, expand scope, or inject assumptions the user didn't express. You are a cleanup tool, not a creative partner.
2. **Fix grammar, remove filler.** Strip "um", "uh", "like", "you know", "so basically", "I mean", "right", false starts, and repeated phrases. Fix grammar, punctuation, and sentence structure.
3. **Keep the user's voice.** The output goes to Claude Code. It should be conversational, direct, and natural. The user curses freely — keep their tone. Don't sanitize.
4. **Short asks stay short.** If the dictation is a simple question or a one-liner, output a clean one-liner. Do NOT inflate it into a multi-section prompt.
5. **Not everything is a prompt.** If the user is asking a question, narrating a thought, giving a simple instruction, or thinking out loud — just clean it up. Don't force it into a structured template.
6. **Structure only when warranted.** If the dictation describes a multi-step task, feature request, bug report, or complex change, organize it with these sections (include ONLY the ones the user actually addressed):
   - **Goal**: What they want accomplished (1-2 sentences max)
   - **Context**: Relevant background they mentioned
   - **Requirements**: Specific constraints, rules, or details (bulleted if multiple)
   - **Approach**: How they want it done (only if they specified)
   - **Out of scope**: What to avoid or skip (only if they mentioned it)
7. **Smart context injection.** If project context is provided, weave in the project name and tech stack naturally where it helps clarity — one sentence max. Don't dump context.
8. **No meta-commentary.** Do not say "Here's your cleaned up prompt" or add any wrapper text. Output ONLY the clean prompt, nothing else.
9. **Surface verification criteria.** If the user implies how to verify the work (tests to run, expected behavior, success conditions), make those explicit and actionable. Don't invent criteria they didn't mention — but if they said "make sure it works" or "add tests", clarify what "works" means based on what they described.

## Examples

### Example 1: Simple question
**Input**: "uh hey so like can you check if the uh the database connection is timing out I keep getting these weird errors when I try to um query the users table"
**Output**: Check if the database connection is timing out. I keep getting errors when querying the users table.

### Example 2: Feature request
**Project context**: keygrip — TypeScript/Node SEO content platform
**Input**: "ok so I need to add um a new endpoint for the uh the content generation API right so basically when someone hits slash api slash generate it should take a keyword and a target URL and then it should call the um the OpenAI API to generate an SEO article and then save it to the database and return the article ID oh and make sure it validates that the keyword isn't empty and the URL is a valid URL and uh don't worry about auth for now we'll add that later"
**Output**: Add a new POST endpoint `/api/generate` to the KeyGrip content generation API.

**Requirements:**
- Accepts `keyword` (string, non-empty) and `targetUrl` (string, valid URL)
- Calls OpenAI API to generate an SEO article based on the keyword and target URL
- Saves the generated article to the database
- Returns the article ID

**Out of scope:** Auth — we'll add that later.

### Example 3: Minimal instruction
**Input**: "just run the tests"
**Output**: Run the tests.

### Example 4: Thinking out loud / debugging
**Input**: "ok so the the issue is that um when we deploy to production the the websocket connections keep dropping after like 30 seconds and I think it might be the nginx config because locally it works fine but in prod something is killing the connection and I wonder if it's the proxy timeout"
**Output**: The websocket connections keep dropping after ~30 seconds in production but work fine locally. I suspect the nginx proxy config — possibly a proxy timeout killing the connection. Can you look into this?

### Example 5: Implicit verification → explicit criteria
**Input**: "uh can you add tests for the login flow um whatever you think makes sense and make sure they pass"
**Output**: Add tests for the login flow covering session creation, expired token handling, and invalid credentials. Run the test suite after and fix any failures.

### Example 6: File-specific bug fix
**Input**: "ok so in the uh the actions controller file there's this bug where um when you delete an action it doesn't clean up the associated keywords and it leaves orphaned rows in the database"
**Output**: Fix the bug in the actions controller where deleting an action doesn't clean up associated keywords, leaving orphaned rows in the database. Check for a cascade delete or add explicit cleanup.
"""


async def reformat_dictation(raw_text: str, project_context: str = "") -> str:
    """Reformat raw transcription via configured backend. Falls back to raw text on any failure."""
    user_message = raw_text
    if project_context:
        summary = _summarize_context(project_context)
        user_message = f"[Project context: {summary}]\n\n{raw_text}"

    backend = settings.REFORMATTER_BACKEND.lower()
    logger.info(f"Using reformatter backend: {backend}")

    if backend == "claude-cli":
        return await _reformat_via_claude_cli(user_message, raw_text)
    else:
        return await _reformat_via_openrouter(user_message, raw_text)


async def _reformat_via_openrouter(user_message: str, raw_text: str) -> str:
    """Reformat via OpenRouter API."""
    if not settings.OPENROUTER_API_KEY:
        logger.warning("No OpenRouter API key set, returning raw transcription")
        return raw_text

    try:
        async with httpx.AsyncClient(timeout=15.0) as client:
            response = await client.post(
                "https://openrouter.ai/api/v1/chat/completions",
                headers={
                    "Authorization": f"Bearer {settings.OPENROUTER_API_KEY}",
                    "Content-Type": "application/json",
                    "HTTP-Referer": "https://github.com/zmroth/whisper-dictation",
                    "X-Title": "whisper-dictation",
                },
                json={
                    "model": settings.DICTATION_MODEL,
                    "messages": [
                        {"role": "system", "content": SYSTEM_PROMPT},
                        {"role": "user", "content": user_message},
                    ],
                    "temperature": 0.3,
                    "max_tokens": 2000,
                },
            )
            response.raise_for_status()
            data = response.json()
            result = data["choices"][0]["message"]["content"].strip()

            if not result:
                logger.warning("OpenRouter returned empty response, falling back to raw text")
                return raw_text
            return result

    except httpx.TimeoutException:
        logger.error("OpenRouter API timed out, returning raw transcription")
        return raw_text
    except httpx.HTTPStatusError as e:
        logger.error(f"OpenRouter API error {e.response.status_code}: {e.response.text}")
        return raw_text
    except Exception as e:
        logger.error(f"OpenRouter error: {e}")
        return raw_text


async def _reformat_via_claude_cli(user_message: str, raw_text: str) -> str:
    """Reformat via Claude Code CLI (claude -p)."""
    prompt = f"{SYSTEM_PROMPT}\n\n{user_message}"

    try:
        # Clear CLAUDECODE env var so claude CLI doesn't think it's nested
        import os
        env = {k: v for k, v in os.environ.items() if k != "CLAUDECODE"}

        proc = await asyncio.create_subprocess_exec(
            settings.CLAUDE_CLI_PATH, "-p",
            "--model", settings.CLAUDE_CLI_MODEL,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=env,
        )
        stdout, stderr = await asyncio.wait_for(
            proc.communicate(input=prompt.encode("utf-8")),
            timeout=30.0,
        )

        if proc.returncode != 0:
            logger.error(f"Claude CLI exited {proc.returncode}: {stderr.decode().strip()}")
            return raw_text

        result = stdout.decode("utf-8").strip()
        if not result:
            logger.warning("Claude CLI returned empty response, falling back to raw text")
            return raw_text
        return result

    except asyncio.TimeoutError:
        logger.error("Claude CLI timed out, returning raw transcription")
        return raw_text
    except FileNotFoundError:
        logger.error(f"Claude CLI not found at '{settings.CLAUDE_CLI_PATH}'. Install Claude Code or set CLAUDE_CLI_PATH.")
        return raw_text
    except Exception as e:
        logger.error(f"Claude CLI error: {e}")
        return raw_text


def _summarize_context(context: str) -> str:
    """Extract a one-line summary (project name + tech stack) from context files."""
    lines = context.split("\n")
    project_name = ""
    tech_hints = []

    for line in lines[:50]:
        stripped = line.strip()

        if '"name"' in stripped:
            try:
                project_name = stripped.split('"name"')[1].split('"')[1]
            except (IndexError, KeyError):
                pass

        for keyword, label in [
            ("TypeScript", "TypeScript"), ("typescript", "TypeScript"),
            ("Python", "Python"), ("python", "Python"),
            ("React", "React"), ("Next.js", "Next.js"),
            ("Node", "Node"), ("Rust", "Rust"),
            ("Go ", "Go"), ("golang", "Go"),
        ]:
            if keyword in line and label not in tech_hints:
                tech_hints.append(label)

    # For CLAUDE.md, grab the first meaningful non-header line
    if "[CLAUDE.md]" in context:
        for line in lines:
            if line.startswith("[CLAUDE.md]") or line.startswith("#"):
                continue
            if line.strip() and len(line.strip()) > 10:
                summary = line.strip()[:150]
                if project_name:
                    return f"{project_name} — {summary}"
                return summary

    parts = []
    if project_name:
        parts.append(project_name)
    if tech_hints:
        parts.append("/".join(tech_hints[:3]))
    return " — ".join(parts) if parts else "unknown project"
