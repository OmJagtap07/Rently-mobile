import {randomUUID} from "node:crypto";
import {HttpsError} from "firebase-functions/v2/https";
import type {Firestore} from "firebase-admin/firestore";
import {
  decryptUploadToken,
  encryptUploadToken,
  identifyImageFormat,
  type CloudinaryGateway,
  type UploadTokenPayload,
} from "./payment_upload";

export const propertyQrImageMaxBytes = 5_000_000;
export const propertyQrImagePermissionMs = 10 * 60 * 1000;
const propertyQrImageFolder = "rently/property-qr-codes";
const imageMimeTypes: Record<string, string> = {
  jpeg: "image/jpeg",
  png: "image/png",
  webp: "image/webp",
};

interface PropertyQrUploadServiceOptions {
  db: Firestore;
  tokenSecret?: string;
  uploadUrl?: string;
  cloudName?: string;
  cloudinary?: CloudinaryGateway;
  now?: () => number;
}

interface PropertyQrUploadHttpRequest {
  method?: string;
  header(name: string): string | undefined;
  rawBody: Buffer;
}

interface PropertyQrUploadHttpResponse {
  set(name: string, value: string): unknown;
  status(code: number): PropertyQrUploadHttpResponse;
  json(body: unknown): unknown;
}

interface PropertyQrUploadService {
  prepare(
    uid: string | undefined,
    role: unknown,
    input: unknown,
  ): Promise<{success: true; uploadUrl: string; uploadToken: string}>;
  upload(
    token: string | undefined,
    bytes: Buffer,
    contentType?: string,
  ): Promise<{success: true; secureUrl: string}>;
}

/**
 * Checks whether a value is a non-array object.
 * @param {unknown} value Candidate object
 * @return {boolean} Whether the value is a record
 */
function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

/**
 * Normalizes an image format accepted by the QR upload endpoint.
 * @param {unknown} value Candidate image format
 * @return {?string} Normalized format, or null when unsupported
 */
function normalizeFormat(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const format = value.toLowerCase();
  if (format === "jpg") return "jpeg";
  return format in imageMimeTypes ? format : null;
}

/**
 * Creates an HTTP error with a response status.
 * @param {number} status HTTP status
 * @param {string} message Safe client-facing message
 * @return {Error} Error carrying an HTTP status property
 */
function uploadError(
  status: number,
  message: string,
): Error & {status: number} {
  return Object.assign(new Error(message), {status});
}

/**
 * Compares formats while accepting JPG and JPEG as equivalent.
 * @param {string} expected Authorized format
 * @param {string} actual Detected format
 * @return {boolean} Whether the formats match
 */
function formatMatches(expected: string, actual: string): boolean {
  return expected === actual ||
    (expected === "jpeg" && actual === "jpg") ||
    (expected === "jpg" && actual === "jpeg");
}

/**
 * Validates the claims embedded in the short-lived upload token.
 * @param {UploadTokenPayload} payload Decrypted token claims
 * @return {boolean} Whether the claims describe a valid QR image upload
 */
function validateTokenPayload(
  payload: UploadTokenPayload,
): payload is UploadTokenPayload & {format: string; expectedBytes: number} {
  return (
    /^[A-Za-z0-9_-]{1,128}$/.test(payload.uid) &&
    /^[0-9a-f-]{36}$/i.test(payload.intentId) &&
    normalizeFormat(payload.format) === payload.format &&
    typeof payload.expectedBytes === "number" &&
    Number.isSafeInteger(payload.expectedBytes) &&
    payload.expectedBytes > 0 &&
    payload.expectedBytes <= propertyQrImageMaxBytes
  );
}

/**
 * Creates a landlord-scoped authorization and upload service.
 * @param {PropertyQrUploadServiceOptions} options Service dependencies
 * @return {PropertyQrUploadService} Upload operations
 */
export function createPropertyQrUploadService(
  options: PropertyQrUploadServiceOptions,
): PropertyQrUploadService {
  const {db, tokenSecret, uploadUrl, cloudName, cloudinary} = options;
  const now = options.now ?? Date.now;
  if (tokenSecret !== undefined && tokenSecret.length < 32) {
    throw new Error(
      "PAYMENT_UPLOAD_TOKEN_SECRET must be at least 32 characters.",
    );
  }

  /**
   * Issues a short-lived permission for one image owned by this landlord.
   * @param {?string} uid Authenticated landlord ID
   * @param {unknown} role Firebase role claim
   * @param {unknown} input Callable request data
   * @return {Promise<object>} Scoped upload permission
   */
  async function prepare(
    uid: string | undefined,
    role: unknown,
    input: unknown,
  ): Promise<{success: true; uploadUrl: string; uploadToken: string}> {
    if (!uid) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    if (role !== "landlord") {
      throw new HttpsError(
        "permission-denied",
        "Only landlords can upload a property QR image.",
      );
    }
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(uid)) {
      throw new HttpsError(
        "permission-denied",
        "The landlord account is invalid.",
      );
    }
    if (!tokenSecret || !uploadUrl) {
      throw new Error("Property QR image upload is not configured.");
    }
    if (!isRecord(input)) {
      throw new HttpsError("invalid-argument", "A valid upload is required.");
    }
    const format = normalizeFormat(input.format);
    const bytes = input.bytes;
    if (
      !format ||
      typeof bytes !== "number" ||
      !Number.isSafeInteger(bytes) ||
      bytes < 1 ||
      bytes > propertyQrImageMaxBytes
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Choose a JPG, PNG, or WebP image no larger than 5 MB.",
      );
    }
    if (input.propertyId !== undefined) {
      const propertyId = input.propertyId;
      if (
        typeof propertyId !== "string" ||
        propertyId.trim().length === 0 ||
        propertyId.length > 128
      ) {
        throw new HttpsError("invalid-argument", "propertyId is invalid.");
      }
      const property = await db.collection("properties").doc(propertyId).get();
      if (!property.exists || property.get("landlordId") !== uid) {
        throw new HttpsError(
          "permission-denied",
          "You do not own this property.",
        );
      }
    }

    const payload: UploadTokenPayload = {
      uid,
      intentId: randomUUID(),
      expiresAt: now() + propertyQrImagePermissionMs,
      format,
      expectedBytes: bytes,
    };
    return {
      success: true,
      uploadUrl,
      uploadToken: encryptUploadToken(payload, tokenSecret),
    };
  }

  /**
   * Verifies the permission and image bytes before sending them to Cloudinary.
   * @param {?string} token Opaque upload permission
   * @param {Buffer} bytes Raw image bytes
   * @param {?string} contentType Declared image MIME type
   * @return {Promise<object>} Verified Cloudinary image URL
   */
  async function upload(
    token: string | undefined,
    bytes: Buffer,
    contentType?: string,
  ): Promise<{success: true; secureUrl: string}> {
    if (!tokenSecret || !cloudinary || !cloudName) {
      throw uploadError(503, "Property QR image upload is not configured.");
    }
    const payload = decryptUploadToken(token, tokenSecret);
    if (
      !payload ||
      payload.expiresAt <= now() ||
      !validateTokenPayload(payload)
    ) {
      throw uploadError(
        401,
        "The QR image upload permission is invalid or expired.",
      );
    }
    if (!Buffer.isBuffer(bytes) || bytes.length < 1) {
      throw uploadError(400, "A non-empty image body is required.");
    }
    if (bytes.length > propertyQrImageMaxBytes) {
      throw uploadError(413, "QR image exceeds 5,000,000 bytes.");
    }
    const actualFormat = identifyImageFormat(bytes);
    if (!actualFormat || !formatMatches(payload.format, actualFormat)) {
      throw uploadError(415, "Choose a valid JPG, PNG, or WebP image.");
    }
    if (payload.expectedBytes !== bytes.length) {
      throw uploadError(
        400,
        "Image size does not match the upload permission.",
      );
    }
    if (
      contentType !== undefined &&
      contentType.trim().toLowerCase().split(";")[0] !==
        imageMimeTypes[actualFormat]
    ) {
      throw uploadError(415, "Content-Type does not match the uploaded image.");
    }

    const folder = `${propertyQrImageFolder}/${payload.uid}`;
    let asset;
    try {
      asset = await cloudinary.upload(
        bytes,
        actualFormat,
        payload.intentId,
        folder,
      );
    } catch {
      throw uploadError(502, "Cloudinary could not store the QR image.");
    }
    const secureUrl = new URL(asset.secureUrl);
    const decodedPath = decodeURIComponent(secureUrl.pathname);
    if (
      asset.publicId !== payload.intentId ||
      asset.folder !== folder ||
      asset.resourceType !== "image" ||
      !formatMatches(actualFormat, asset.format) ||
      asset.bytes !== bytes.length ||
      secureUrl.protocol !== "https:" ||
      secureUrl.hostname !== "res.cloudinary.com" ||
      secureUrl.username.length > 0 ||
      secureUrl.password.length > 0 ||
      !decodedPath.startsWith(`/${cloudName}/image/upload/`) ||
      !decodedPath.endsWith(`/${payload.intentId}.${asset.format}`)
    ) {
      try {
        await cloudinary.delete(payload.intentId, folder);
      } catch {
        throw uploadError(
          502,
          "Cloudinary returned invalid QR image data and cleanup failed.",
        );
      }
      throw uploadError(502, "Cloudinary returned invalid QR image data.");
    }
    return {success: true, secureUrl: asset.secureUrl};
  }

  return {prepare, upload};
}

/**
 * Builds an HTTP handler for bounded, authenticated QR image uploads.
 * @param {Function} getService Lazily creates the upload service
 * @param {Function} logServerError Server-side error logger
 * @return {Function} HTTP upload handler
 */
export function createPropertyQrUploadHttpHandler(
  getService: () => PropertyQrUploadService,
  logServerError: (error: unknown) => void,
): (
  request: PropertyQrUploadHttpRequest,
  response: PropertyQrUploadHttpResponse,
) => Promise<void> {
  return async (request, response) => {
    response.set("Cache-Control", "no-store");
    response.set("X-Content-Type-Options", "nosniff");
    if (request.method !== "POST") {
      response.status(405).json({error: "Only POST is supported."});
      return;
    }

    const rawLength = request.header("content-length");
    if (rawLength !== undefined) {
      if (!/^[0-9]+$/.test(rawLength)) {
        response.status(400).json({error: "Invalid Content-Length."});
        return;
      }
      if (Number(rawLength) > propertyQrImageMaxBytes) {
        response.status(413).json({
          error: "QR image exceeds 5,000,000 bytes.",
        });
        return;
      }
    }
    const contentType = request
      .header("content-type")
      ?.split(";")[0]
      .trim()
      .toLowerCase();
    if (!contentType || !Object.values(imageMimeTypes).includes(contentType)) {
      response.status(415).json({
        error: "Content-Type must be JPEG, PNG, or WebP.",
      });
      return;
    }
    if (!Buffer.isBuffer(request.rawBody) || request.rawBody.length === 0) {
      response.status(400).json({error: "A non-empty image body is required."});
      return;
    }
    if (request.rawBody.length > propertyQrImageMaxBytes) {
      response.status(413).json({
        error: "QR image exceeds 5,000,000 bytes.",
      });
      return;
    }
    const authorization = request.header("authorization");
    const token = authorization?.startsWith("Bearer ") ?
      authorization.slice("Bearer ".length).trim() :
      undefined;
    try {
      response
        .status(200)
        .json(await getService().upload(token, request.rawBody, contentType));
    } catch (error) {
      const status =
        error !== null &&
        typeof error === "object" &&
        "status" in error &&
        typeof error.status === "number" ?
          error.status :
          500;
      if (status >= 500) logServerError(error);
      const message =
        error instanceof Error && status < 500 ?
          error.message :
          "QR image upload could not be completed.";
      response.status(status).json({error: message});
    }
  };
}
