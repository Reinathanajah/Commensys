from __future__ import annotations

from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints

Category = Literal["medical", "accident", "fire", "security", "facility", "other", "sos"]
Severity = Literal["low", "medium", "high", "critical"]
Urgency = Literal["P1", "P2", "P3", "P4"]
LocationSource = Literal["gps", "manual", "network"]

NonBlank = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]
Latitude = Annotated[float, Field(ge=-90, le=90, allow_inf_nan=False)]
Longitude = Annotated[float, Field(ge=-180, le=180, allow_inf_nan=False)]
AccuracyM = Annotated[float, Field(ge=0, allow_inf_nan=False)]


class RequestModel(BaseModel):
    """Base schema rejecting unknown fields (`extra='forbid'`) with HTTP 422."""

    model_config = ConfigDict(extra="forbid")
