"""Indonesian address deconstructor, forward search, and reverse geocoding exports."""

from __future__ import annotations

from .address_parser import (
    INDONESIAN_PROVINCES,
    compose_indonesian_location,
    deconstruct_indonesian_address,
    is_raw_or_seed_location_name,
    is_valid_indonesian_location,
    resolve_accurate_province,
    sign_location_token,
    strip_trailing_coords,
    verify_location_token,
)
from .city_index import ID_BOUNDS, INDONESIAN_CITY_INDEX, is_within_indonesia_bounds, nearest_indonesian_location
from .auto_locate_stack import auto_locate_device, set_autolocate_transport_for_tests
from .providers import reset_provider_state
from .resolver import (
    normalize_ticket_location_sync,
    reset_geocoder_cache,
    reverse_geocode_indonesia,
    search_indonesian_locations,
)
from .wilayah_indonesia import (
    fetch_districts,
    fetch_provinces,
    fetch_regencies,
    fetch_villages,
    reset_wilayah_cache,
    set_wilayah_transport_for_tests,
)
from .wilayah_geometry import (
    distance_to_multipolygon_m,
    fetch_region_boundary,
    reset_boundary_cache,
    set_boundary_transport_for_tests,
)
from .wilayah_resolver import resolve_wilayah_location
from .wilayah_spatial import apply_incident_spatial_filter, filter_tickets_by_spatial_scope

__all__ = [
    "ID_BOUNDS",
    "INDONESIAN_CITY_INDEX",
    "INDONESIAN_PROVINCES",
    "apply_incident_spatial_filter",
    "auto_locate_device",
    "compose_indonesian_location",
    "deconstruct_indonesian_address",
    "distance_to_multipolygon_m",
    "fetch_districts",
    "fetch_provinces",
    "fetch_regencies",
    "fetch_region_boundary",
    "fetch_villages",
    "filter_tickets_by_spatial_scope",
    "is_raw_or_seed_location_name",
    "is_valid_indonesian_location",
    "is_within_indonesia_bounds",
    "nearest_indonesian_location",
    "normalize_ticket_location_sync",
    "reset_boundary_cache",
    "reset_geocoder_cache",
    "reset_provider_state",
    "reset_wilayah_cache",
    "resolve_accurate_province",
    "resolve_wilayah_location",
    "reverse_geocode_indonesia",
    "search_indonesian_locations",
    "set_autolocate_transport_for_tests",
    "set_boundary_transport_for_tests",
    "set_wilayah_transport_for_tests",
    "sign_location_token",
    "strip_trailing_coords",
    "verify_location_token",
]
