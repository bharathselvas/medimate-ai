from __future__ import annotations

from io import BytesIO
from dataclasses import dataclass
from datetime import date
from html import unescape
from ipaddress import ip_address
import re
from urllib.parse import unquote_plus, urlsplit, urlunsplit

from bs4 import BeautifulSoup
from pypdf import PdfReader

from app.services.errors import KnowledgeDocumentError

_TRUSTED_PUBLISHERS = {
    "medlineplus.gov": (
        "MedlinePlus, U.S. National Library of Medicine",
        "United States",
    ),
    "dailymed.nlm.nih.gov": (
        "DailyMed, U.S. National Library of Medicine",
        "United States",
    ),
    "mohfw.gov.in": (
        "Ministry of Health and Family Welfare, Government of India",
        "India",
    ),
    "nhm.gov.in": ("National Health Mission, Government of India", "India"),
    "icmr.gov.in": ("Indian Council of Medical Research", "India"),
    "ncdc.mohfw.gov.in": (
        "National Centre for Disease Control, Government of India",
        "India",
    ),
    "dghs.mohfw.gov.in": (
        "Directorate General of Health Services, Government of India",
        "India",
    ),
    "cdsco.gov.in": (
        "Central Drugs Standard Control Organisation, Government of India",
        "India",
    ),
}
_BLOCKED_QUERY_KEYS = {
    "access_token",
    "api_key",
    "apikey",
    "auth",
    "key",
    "password",
    "secret",
    "token",
}
_MAX_PDF_PAGES = 1000
_MULTI_SPACE = re.compile(r"[^\S\n]+")


@dataclass(frozen=True)
class TrustedPublisher:
    publisher: str
    jurisdiction: str


@dataclass(frozen=True)
class DocumentSection:
    heading: str | None
    text: str
    page_number: int | None = None


@dataclass(frozen=True)
class ExtractedDocument:
    title: str | None
    publication_date: date | None
    sections: list[DocumentSection]
    document_type: str


@dataclass(frozen=True)
class TextChunk:
    text: str
    section_heading: str | None
    page_number: int | None
    chunk_index: int


def trusted_publisher_for_url(source_url: str) -> tuple[str, TrustedPublisher]:
    try:
        parts = urlsplit(source_url.strip())
        hostname = (parts.hostname or "").casefold().rstrip(".")
        port = parts.port
    except ValueError:
        raise KnowledgeDocumentError(
            "Source URL is invalid", "invalid_source_url"
        ) from None

    if (
        parts.scheme.casefold() != "https"
        or not hostname
        or parts.username is not None
        or parts.password is not None
        or port not in (None, 443)
    ):
        raise KnowledgeDocumentError(
            "Only HTTPS URLs on approved public medical source domains are allowed",
            "untrusted_source",
        )
    try:
        ip_address(hostname)
    except ValueError:
        pass
    else:
        raise KnowledgeDocumentError(
            "IP-address source URLs are not allowed", "untrusted_source"
        )

    query_keys = {
        re.sub(r"[^a-z0-9]", "", unquote_plus(item.partition("=")[0]).casefold())
        for item in parts.query.split("&")
        if item
    }
    blocked_query_keys = {
        re.sub(r"[^a-z0-9]", "", key) for key in _BLOCKED_QUERY_KEYS
    } | {"signature", "credential"}
    if any(
        key in blocked_query_keys
        or any(
            marker in key
            for marker in (
                "apikey",
                "token",
                "auth",
                "password",
                "secret",
                "signature",
                "credential",
            )
        )
        for key in query_keys
    ):
        raise KnowledgeDocumentError(
            "Source URLs must not contain credentials or secret query parameters",
            "invalid_source_url",
        )

    trusted_domain = next(
        (
            domain
            for domain in _TRUSTED_PUBLISHERS
            if hostname == domain or hostname.endswith(f".{domain}")
        ),
        None,
    )
    if trusted_domain is None:
        raise KnowledgeDocumentError(
            "Source URL is outside the trusted medical source allowlist",
            "untrusted_source",
        )

    canonical_url = urlunsplit(
        (
            "https",
            hostname,
            parts.path or "/",
            parts.query,
            "",
        )
    )
    publisher, jurisdiction = _TRUSTED_PUBLISHERS[trusted_domain]
    return canonical_url, TrustedPublisher(publisher, jurisdiction)


def _clean_text(value: str) -> str:
    value = unescape(value).replace("\x00", "")
    lines = [_MULTI_SPACE.sub(" ", line).strip() for line in value.splitlines()]
    paragraphs: list[str] = []
    for line in lines:
        if line:
            paragraphs.append(line)
        elif paragraphs and paragraphs[-1] != "":
            paragraphs.append("")
    return "\n".join(paragraphs).strip()


def _publication_date(meta_values: list[str]) -> date | None:
    for value in meta_values:
        normalized = value.strip()
        if not normalized:
            continue
        try:
            return date.fromisoformat(normalized[:10])
        except ValueError:
            continue
    return None


def _extract_html(content: bytes) -> ExtractedDocument:
    try:
        soup = BeautifulSoup(content, "html.parser")
    except Exception:
        raise KnowledgeDocumentError(
            "Trusted HTML document could not be parsed", "unsupported_document"
        ) from None

    title_tag = soup.find("h1") or soup.find("title")
    title = _clean_text(title_tag.get_text(" ", strip=True)) if title_tag else None
    date_values: list[str] = []
    for element in soup.find_all("meta"):
        key = str(
            element.get("name")
            or element.get("property")
            or element.get("itemprop")
            or ""
        ).casefold()
        if key in {
            "date",
            "datepublished",
            "datemodified",
            "dc.date",
            "dcterms.date",
            "dcterms.modified",
            "article:published_time",
            "article:modified_time",
        }:
            value = element.get("content")
            if isinstance(value, str):
                date_values.append(value)

    for element in soup(
        ["script", "style", "nav", "footer", "header", "aside", "form", "noscript"]
    ):
        element.decompose()

    root = soup.find("main") or soup.find("article") or soup.body or soup
    current_heading: str | None = None
    sections: list[DocumentSection] = []
    for element in root.find_all(
        ["h1", "h2", "h3", "h4", "h5", "h6", "p", "li", "blockquote", "dt", "dd"]
    ):
        text = _clean_text(element.get_text(" ", strip=True))
        if not text:
            continue
        if element.name and element.name.startswith("h"):
            current_heading = text[:500]
        else:
            sections.append(DocumentSection(current_heading, text))

    if not sections:
        body_text = _clean_text(root.get_text("\n", strip=True))
        if body_text:
            sections.append(DocumentSection(None, body_text))
    if not any(section.text.strip() for section in sections):
        raise KnowledgeDocumentError(
            "Trusted HTML document contains no extractable text",
            "empty_document",
        )
    return ExtractedDocument(
        title=title,
        publication_date=_publication_date(date_values),
        sections=sections,
        document_type="web_page",
    )


def _extract_pdf(content: bytes) -> ExtractedDocument:
    if not content.startswith(b"%PDF-"):
        raise KnowledgeDocumentError(
            "Local PDF file is malformed", "malformed_document"
        )
    try:
        reader = PdfReader(BytesIO(content), strict=True)
        if reader.is_encrypted:
            raise KnowledgeDocumentError(
                "Encrypted PDFs are not supported", "unsupported_document"
            )
        if not reader.pages or len(reader.pages) > _MAX_PDF_PAGES:
            raise KnowledgeDocumentError(
                "PDF page count is empty or exceeds the supported limit",
                "unsupported_document",
            )
        info = reader.metadata
        title = _clean_text(str(info.title)) if info and info.title else None
        sections = []
        for index, page in enumerate(reader.pages, start=1):
            text = _clean_text(page.extract_text() or "")
            if not text:
                raise KnowledgeDocumentError(
                    "PDF contains a scanned or unreadable page; OCR is not supported",
                    "scanned_pdf_unsupported",
                )
            sections.append(
                DocumentSection(
                    heading=None,
                    text=text,
                    page_number=index,
                )
            )
    except KnowledgeDocumentError:
        raise
    except Exception:
        raise KnowledgeDocumentError(
            "Local PDF could not be extracted", "malformed_document"
        ) from None

    if not sections:
        raise KnowledgeDocumentError(
            "PDF contains no extractable text; scanned PDFs require a separate OCR pipeline",
            "scanned_pdf_unsupported",
        )
    return ExtractedDocument(
        title=title,
        publication_date=None,
        sections=sections,
        document_type="pdf",
    )


def _markdown_sections(text: str) -> list[DocumentSection]:
    sections: list[DocumentSection] = []
    heading: str | None = None
    paragraphs: list[str] = []

    def flush() -> None:
        body = _clean_text("\n\n".join(paragraphs))
        if body:
            sections.append(DocumentSection(heading, body))
        paragraphs.clear()

    for line in text.splitlines():
        stripped = line.strip()
        markdown_heading = re.match(r"^#{1,6}\s+(.+)$", stripped)
        if markdown_heading:
            flush()
            heading = _clean_text(markdown_heading.group(1))[:500]
        elif stripped:
            paragraphs.append(stripped)
        elif paragraphs:
            flush()
    flush()
    if not sections and text.strip():
        sections.append(DocumentSection(None, _clean_text(text)))
    return sections


def extract_document(
    content: bytes,
    document_type: str,
    *,
    title_override: str | None = None,
) -> ExtractedDocument:
    if not content:
        raise KnowledgeDocumentError("Document is empty", "empty_document")
    if document_type == "web_page":
        extracted = _extract_html(content)
    elif document_type == "pdf":
        extracted = _extract_pdf(content)
    elif document_type == "text":
        try:
            text = content.decode("utf-8-sig", errors="strict")
        except UnicodeDecodeError:
            raise KnowledgeDocumentError(
                "Text documents must use UTF-8 encoding",
                "unsupported_encoding",
            ) from None
        sections = _markdown_sections(text)
        if not sections:
            raise KnowledgeDocumentError(
                "Text document contains no extractable text", "empty_document"
            )
        extracted = ExtractedDocument(
            title=None,
            publication_date=None,
            sections=sections,
            document_type="text",
        )
    else:
        raise KnowledgeDocumentError(
            "Supported document types are PDF, UTF-8 text, and trusted HTML",
            "unsupported_document",
        )

    title = _clean_text(title_override) if title_override else extracted.title
    if not title:
        raise KnowledgeDocumentError(
            "Document title could not be established; provide its verified title",
            "missing_title",
        )
    return ExtractedDocument(
        title=title,
        publication_date=extracted.publication_date,
        sections=extracted.sections,
        document_type=extracted.document_type,
    )


def chunk_document(
    title: str,
    sections: list[DocumentSection],
    *,
    max_characters: int,
    overlap_characters: int,
) -> list[TextChunk]:
    if overlap_characters >= max_characters:
        raise ValueError("Chunk overlap must be smaller than maximum chunk size")

    chunks: list[TextChunk] = []
    for section in sections:
        heading = section.heading
        prefix_parts = [title]
        if heading:
            prefix_parts.append(heading)
        prefix = "\n".join(prefix_parts) + "\n\n"
        body_limit = max_characters - len(prefix)
        if body_limit <= 1:
            raise ValueError("Chunk size is too small for the document title")
        overlap = min(overlap_characters, body_limit // 2)
        current = ""

        def append_chunk(body: str) -> None:
            chunk_text = prefix + body.strip()
            if body.strip():
                chunks.append(
                    TextChunk(
                        text=chunk_text,
                        section_heading=heading,
                        page_number=section.page_number,
                        chunk_index=len(chunks),
                    )
                )

        def overlap_tail(body: str) -> str:
            if overlap <= 0 or len(body) <= overlap:
                return body.strip()
            tail = body[-overlap:]
            first_space = tail.find(" ")
            return tail[first_space + 1 :].strip() if first_space >= 0 else tail

        def take_prefix(value: str, limit: int) -> tuple[str, str]:
            if len(value) <= limit:
                return value, ""
            split_at = value.rfind(" ", 0, limit + 1)
            if split_at <= 0:
                split_at = limit
            return value[:split_at].strip(), value[split_at:].strip()

        paragraphs = [
            paragraph.strip()
            for paragraph in re.split(r"\n\s*\n", section.text)
            if paragraph.strip()
        ]
        for paragraph in paragraphs:
            remaining = paragraph
            while remaining:
                available = body_limit if not current else body_limit - len(current) - 2
                if available <= 0:
                    append_chunk(current)
                    current = overlap_tail(current)
                    continue
                part, rest = take_prefix(remaining, available)
                if not part:
                    append_chunk(current)
                    current = overlap_tail(current)
                    continue
                current = f"{current}\n\n{part}".strip() if current else part
                remaining = rest
                if remaining:
                    append_chunk(current)
                    current = overlap_tail(current)

        if current:
            append_chunk(current)
    return chunks
