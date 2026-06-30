from fastapi import Request
from fastapi.responses import JSONResponse

from src.core.exceptions import (
    AppError,
    ConflictError,
    ForbiddenError,
    NotFoundError,
    UnauthorizedError,
    ValidationError,
)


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