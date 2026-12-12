import { BadRequestException } from "@nestjs/common";
import { decodeOfferImage } from "../offers/offer-image";
import type { StoreLogoPayload } from "../stores/store-logo";
import { readImageDimensions } from "./image-dimensions";

/// The carousel slot is about 90-110dp high and a phone's width wide, close to
/// 10:3. Recommended upload: 1200 x 360. Anything far from that shape would be
/// cropped on the customer's phone, so it is rejected here.
export const HOME_AD_MIN_WIDTH = 600;
export const HOME_AD_MAX_WIDTH = 4096;
export const HOME_AD_MIN_RATIO = 2.8;
export const HOME_AD_MAX_RATIO = 4;

/// Same upload rules as offer images (PNG/JPEG/WebP, 300 KB, real signature)
/// plus the pixel size.
export function decodeHomeAdImage(
  contentType: string,
  dataBase64: string,
): StoreLogoPayload {
  const image = decodeOfferImage(contentType, dataBase64);
  const size = readImageDimensions(image.contentType, image.data);
  if (!size) {
    throw new BadRequestException("The image dimensions could not be read.");
  }
  const ratio = size.width / size.height;
  if (
    size.width < HOME_AD_MIN_WIDTH ||
    size.width > HOME_AD_MAX_WIDTH ||
    ratio < HOME_AD_MIN_RATIO ||
    ratio > HOME_AD_MAX_RATIO
  ) {
    throw new BadRequestException(
      `The image is ${size.width}x${size.height}. Use a wide image between ` +
        `${HOME_AD_MIN_RATIO}:1 and ${HOME_AD_MAX_RATIO}:1, at least ` +
        `${HOME_AD_MIN_WIDTH} pixels wide (recommended 1200x360).`,
    );
  }
  return image;
}
