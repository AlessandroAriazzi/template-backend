import structlog
from fastapi import Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from src.core.exceptions import (
    AppError,
    ConflictError,
    ForbiddenError,
    NotFoundError,
    UnauthorizedError,
    ValidationError,
)

logger = structlog.get_logger()


async def app_error_handler(request: Request, exc: AppError) -> JSONResponse:
    status_map = {
        NotFoundError: 404,
        ForbiddenError: 403,
        ConflictError: 409,
        ValidationError: 422,
        UnauthorizedError: 401,
    }
    status_code = status_map.get(type(exc), 500)
    return JSONResponse(
        status_code=status_code,
        content={"error": exc.code, "message": exc.message},
    )


async def validation_error_handler(request: Request, exc: RequestValidationError) -> JSONResponse:
    # Rimappa il 422 di Pydantic nello stesso envelope degli AppError.
    return JSONResponse(
        status_code=422,
        content={
            "error": "VALIDATION_ERROR",
            "message": "Richiesta non valida",
            "details": exc.errors(),
        },
    )


async def unhandled_error_handler(request: Request, exc: Exception) -> JSONResponse:
    # Ultima linea: nessun leak di dettagli, log strutturato per il debug.
    logger.exception("unhandled_exception")
    return JSONResponse(
        status_code=500,
        content={"error": "INTERNAL_ERROR", "message": "Errore interno del server"},
    )
