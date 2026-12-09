class NotFoundError(Exception):
    pass


class ConflictError(Exception):
    pass


class InvalidDataError(Exception):
    pass


class ChatRateLimitError(Exception):
    pass


class KnowledgeDocumentError(Exception):
    def __init__(self, message: str, safe_code: str = "invalid_document") -> None:
        super().__init__(message)
        self.safe_code = safe_code


class KnowledgeVectorStoreError(Exception):
    def __init__(
        self, message: str = "The local knowledge vector store is unavailable"
    ) -> None:
        super().__init__(message)


class GeminiError(Exception):
    status_code = 502
    error_code = "gemini_error"


class GeminiConfigurationError(GeminiError):
    status_code = 503
    error_code = "gemini_not_configured"


class GeminiAuthenticationError(GeminiError):
    status_code = 502
    error_code = "gemini_authentication_failed"


class GeminiRateLimitError(GeminiError):
    status_code = 429
    error_code = "gemini_rate_limited"


class GeminiTimeoutError(GeminiError):
    status_code = 504
    error_code = "gemini_timeout"


class GeminiUnavailableError(GeminiError):
    status_code = 503
    error_code = "gemini_unavailable"


class GeminiInvalidResponseError(GeminiError):
    status_code = 502
    error_code = "gemini_invalid_response"


class GeminiRequestError(GeminiError):
    status_code = 502
    error_code = "gemini_request_failed"
