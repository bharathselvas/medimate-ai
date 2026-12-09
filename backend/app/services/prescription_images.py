import io
import os
import uuid
import warnings
from pathlib import Path

from PIL import Image, UnidentifiedImageError

from app.services.errors import InvalidDataError

MAX_PRESCRIPTION_IMAGE_BYTES = 10 * 1024 * 1024
MAX_IMAGE_PIXELS = 40_000_000
_SUPPORTED_FORMATS = {
    "JPEG": ("image/jpeg", ".jpg"),
    "PNG": ("image/png", ".png"),
    "WEBP": ("image/webp", ".webp"),
}


def validate_image(content: bytes) -> tuple[str, str]:
    if not content:
        raise InvalidDataError("The uploaded image is empty")
    if len(content) > MAX_PRESCRIPTION_IMAGE_BYTES:
        raise InvalidDataError("Prescription images must be 10 MB or smaller")

    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(content)) as image:
                image_format = image.format
                if image_format not in _SUPPORTED_FORMATS:
                    raise InvalidDataError(
                        "Upload a valid JPEG, PNG, or WEBP image"
                    )
                width, height = image.size
                if width <= 0 or height <= 0 or width * height > MAX_IMAGE_PIXELS:
                    raise InvalidDataError(
                        "The uploaded image dimensions are not supported"
                    )
                image.verify()
            with Image.open(io.BytesIO(content)) as decoded_image:
                decoded_image.load()
    except InvalidDataError:
        raise
    except (
        Image.DecompressionBombError,
        Image.DecompressionBombWarning,
        OSError,
        UnidentifiedImageError,
        ValueError,
    ):
        raise InvalidDataError("Upload a valid JPEG, PNG, or WEBP image") from None

    return _SUPPORTED_FORMATS[image_format]


def _image_directory(data_directory: Path) -> Path:
    root = data_directory.expanduser().resolve()
    image_directory = root / "prescriptions" / "images"
    image_directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    resolved_directory = image_directory.resolve()
    if not resolved_directory.is_relative_to(root):
        raise InvalidDataError("Prescription image storage path is invalid")
    os.chmod(resolved_directory, 0o700)
    return resolved_directory


def store_image(content: bytes, data_directory: Path) -> Path:
    _, extension = validate_image(content)
    image_directory = _image_directory(data_directory)
    image_path = image_directory / f"{uuid.uuid4().hex}{extension}"
    descriptor = os.open(
        image_path,
        os.O_WRONLY | os.O_CREAT | os.O_EXCL,
        0o600,
    )
    try:
        with os.fdopen(descriptor, "wb") as image_file:
            image_file.write(content)
    except Exception:
        image_path.unlink(missing_ok=True)
        raise
    return image_path


def read_image(image_path: str, data_directory: Path) -> tuple[bytes, str]:
    image_directory = _image_directory(data_directory)
    candidate = Path(image_path).resolve()
    if not candidate.is_relative_to(image_directory) or not candidate.is_file():
        raise InvalidDataError("The stored prescription image is unavailable")

    try:
        with candidate.open("rb") as image_file:
            content = image_file.read(MAX_PRESCRIPTION_IMAGE_BYTES + 1)
    except OSError:
        raise InvalidDataError("The stored prescription image is unavailable") from None
    mime_type, _ = validate_image(content)
    return content, mime_type
