import { BadRequestException } from "@nestjs/common";

const API_KEY_PLACEHOLDER = "{apiKey}";
const ALLOWED_PLACEHOLDERS = new Set(["z", "x", "y", "r", "apiKey"]);
const COMMUNITY_TILE_HOSTS =
  /(^|\.)(openstreetmap\.(org|de|fr)|osm\.org)$/i;

/// Attribution every OpenStreetMap-based map must show, whoever serves it.
export const OPEN_STREET_MAP_ATTRIBUTION = {
  text: "© OpenStreetMap contributors",
  url: "https://www.openstreetmap.org/copyright",
} as const;

/// Rejects anything that is not a usable, permitted tile URL template.
///
/// - https only, with {z}, {x} and {y};
/// - never OpenStreetMap's own public tile servers: their usage policy does
///   not fit an app's production map;
/// - no API key written inside the template: the key belongs in the
///   MAP_TILE_API_KEY environment variable, referenced as {apiKey}.
export function assertTileUrlTemplate(template: string): void {
  let url: URL;
  try {
    url = new URL(template.replace(/\{\w+\}/g, "0"));
  } catch {
    throw new BadRequestException("The tile URL is not valid.");
  }
  if (url.protocol !== "https:" || url.username || url.password) {
    throw new BadRequestException("The tile URL must start with https://.");
  }
  const placeholders = [...template.matchAll(/\{(\w+)\}/g)].map((m) => m[1]);
  if (["z", "x", "y"].some((p) => !placeholders.includes(p))) {
    throw new BadRequestException(
      "The tile URL must contain {z}, {x} and {y}.",
    );
  }
  if (placeholders.some((p) => !ALLOWED_PLACEHOLDERS.has(p))) {
    throw new BadRequestException(
      "The tile URL may only use {z}, {x}, {y}, {r} and {apiKey}.",
    );
  }
  if (COMMUNITY_TILE_HOSTS.test(url.hostname)) {
    throw new BadRequestException(
      "OpenStreetMap's public tile servers may not be used as the app's map service.",
    );
  }
  for (const name of url.searchParams.keys()) {
    if (
      /key|token/i.test(name) &&
      !template.includes(`${name}=${API_KEY_PLACEHOLDER}`)
    ) {
      throw new BadRequestException(
        "Do not write the API key in the tile URL. Use {apiKey} and set MAP_TILE_API_KEY on the server.",
      );
    }
  }
}

export interface StoredTileSettings {
  tilesEnabled: boolean;
  tileUrlTemplate: string | null;
  tileAttribution: string | null;
}

export function needsApiKey(template: string | null): boolean {
  return !!template?.includes(API_KEY_PLACEHOLDER);
}

/// The URL template ready for the app, or null when tiles must stay off. The
/// key reaches the app because every tile request carries it: restrict it at
/// the provider, and rotate it on the server without an app update.
export function resolveTileUrl(
  settings: StoredTileSettings,
  apiKey: string | undefined,
): string | null {
  const template = settings.tileUrlTemplate;
  if (!settings.tilesEnabled || !template || !settings.tileAttribution) {
    return null;
  }
  if (!needsApiKey(template)) return template;
  return apiKey
    ? template.replaceAll(API_KEY_PLACEHOLDER, encodeURIComponent(apiKey))
    : null;
}
