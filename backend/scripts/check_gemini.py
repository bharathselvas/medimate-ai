#!/usr/bin/env python3
"""List Gemini models available to this key and test explicitly selected models."""

import argparse
import asyncio
from pathlib import Path
import re
import sys

from google import genai
from google.genai import errors as genai_errors
from google.genai import types

BACKEND_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BACKEND_DIR))

from app.config import Settings  # noqa: E402
from app.services.gemini import _GEMINI_API_VERSION  # noqa: E402

_PROMPT = "Reply exactly: MediMate live API connection successful."
_SAFE_ERROR = re.compile(r"(?i)(api[_ -]?key|authorization|bearer)\s*[:=]\s*\S+")


def _model_id(name: str) -> str:
    return name.removeprefix("models/")


def _safe_provider_message(error: genai_errors.APIError, api_key: str) -> str:
    message = getattr(error, "message", None)
    if not isinstance(message, str):
        return "Provider did not return a safe error message."
    message = message.replace(api_key, "[redacted]")
    message = _SAFE_ERROR.sub("[redacted]", message)
    return message[:500] or "Provider did not return a safe error message."


def _read_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--model",
        help=(
            "Also test this exact model ID, if it appears in the accessible "
            "generateContent model list."
        ),
    )
    return parser.parse_args()


async def _run() -> int:
    args = _read_args()
    app_settings = Settings(_env_file=BACKEND_DIR / ".env")
    secret = app_settings.gemini_api_key
    api_key = secret.get_secret_value().strip() if secret else ""
    if not api_key or api_key.casefold() in {
        "your-gemini-api-key",
        "your_api_key",
        "replace-me",
        "changeme",
    }:
        print("GEMINI_API_KEY is not configured; no request was made.")
        return 2

    client = genai.Client(
        api_key=api_key,
        http_options=types.HttpOptions(
            timeout=int(app_settings.gemini_request_timeout_seconds * 1000),
            retry_options=types.HttpRetryOptions(attempts=1),
            api_version=_GEMINI_API_VERSION,
        ),
    )
    print("Gemini Developer API base: https://generativelanguage.googleapis.com/")
    print(f"Gemini API version: {_GEMINI_API_VERSION}")
    print(f"Configured model: {app_settings.gemini_model}")
    try:
        try:
            models = list(client.models.list())
        except genai_errors.APIError as error:
            print(f"Model listing failed (HTTP {error.code}).")
            print(_safe_provider_message(error, api_key))
            return 1

        model_methods: dict[str, list[str]] = {}
        print("Accessible models:")
        for model in models:
            name = getattr(model, "name", None)
            if not isinstance(name, str) or not name:
                continue
            methods = getattr(model, "supported_actions", None) or []
            model_id = _model_id(name)
            method_names = [str(method) for method in methods]
            model_methods[model_id] = method_names
            print(f"- {model_id}: {', '.join(method_names) or 'methods unspecified'}")

        generation_models = {
            model_id
            for model_id, methods in model_methods.items()
            if any(method.casefold() == "generatecontent" for method in methods)
        }
        print("Models supporting generateContent:")
        if generation_models:
            for model_id in sorted(generation_models):
                print(f"- {model_id}")
        else:
            print("- none")

        configured_id = _model_id(app_settings.gemini_model)
        if configured_id not in model_methods:
            print(
                f"Configured model '{configured_id}' does not appear in the "
                "models accessible to this API key."
            )
        elif configured_id not in generation_models:
            print(
                f"Configured model '{configured_id}' is listed but does not "
                "advertise generateContent support."
            )

        selected_id = _model_id(args.model) if args.model else None
        if selected_id and selected_id not in generation_models:
            print(
                f"Selected model '{selected_id}' is not listed as supporting "
                "generateContent; it was not tested."
            )
            return 2

        tests: list[str] = []
        if configured_id in generation_models:
            tests.append(configured_id)
        elif not selected_id:
            print("No configured generation-capable model was found to test.")
            return 2
        if selected_id and selected_id != configured_id:
            tests.append(selected_id)
        if not tests:
            print("There is no model to test.")
            return 2

        failed = False
        for model_id in tests:
            print(f"Testing {model_id} with the synthetic prompt...")
            try:
                response = await asyncio.wait_for(
                    client.aio.models.generate_content(
                        model=model_id,
                        contents=_PROMPT,
                        config=types.GenerateContentConfig(
                            temperature=0,
                            max_output_tokens=80,
                        ),
                    ),
                    timeout=app_settings.gemini_request_timeout_seconds,
                )
            except genai_errors.APIError as error:
                failed = True
                print(f"Generation failed (HTTP {error.code}).")
                print(_safe_provider_message(error, api_key))
                continue
            except TimeoutError:
                failed = True
                print("Generation timed out.")
                continue
            except Exception:
                failed = True
                print("Generation failed due to a transport or SDK error.")
                continue

            text = getattr(response, "text", None)
            if isinstance(text, str) and text.strip():
                print(f"Successful response from {model_id}:")
                print(text.strip())
            else:
                failed = True
                print(f"{model_id} returned no text response.")
        return 1 if failed else 0
    finally:
        await client.aio.aclose()
        client.close()


if __name__ == "__main__":
    raise SystemExit(asyncio.run(_run()))
