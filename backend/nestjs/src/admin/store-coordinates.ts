import { BadRequestException } from "@nestjs/common";

export interface StoreCoordinatesInput {
  latitude?: number | null;
  longitude?: number | null;
}

/// Validates both GPS coordinates as one value.
///
///   both omitted -> {}                (keep the stored position)
///   both null    -> both null         (clear the position)
///   both numbers -> the new position
///
/// Anything else is rejected, so a store can never have half a position. The
/// numeric ranges are checked by the DTO and by a database CHECK.
export function resolveStoreCoordinates(dto: StoreCoordinatesInput): {
  latitude?: number | null;
  longitude?: number | null;
} {
  const { latitude, longitude } = dto;
  if (latitude === undefined && longitude === undefined) return {};
  if (latitude === null && longitude === null) {
    return { latitude: null, longitude: null };
  }
  if (typeof latitude !== "number" || typeof longitude !== "number") {
    throw new BadRequestException(
      "latitude and longitude must be sent together.",
    );
  }
  // (0, 0) is the usual result of an empty or failed location, never a store.
  if (latitude === 0 && longitude === 0) {
    throw new BadRequestException("Coordinates 0, 0 are not a real location.");
  }
  return { latitude, longitude };
}
