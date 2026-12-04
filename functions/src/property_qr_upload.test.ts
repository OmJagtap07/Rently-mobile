import {deflateSync} from "node:zlib";
import type {Firestore} from "firebase-admin/firestore";
import {
  createPropertyQrUploadService,
  propertyQrImagePermissionMs,
} from "./property_qr_upload";
import type {CloudinaryAsset, CloudinaryGateway} from "./payment_upload";

const tokenSecret = "test-property-qr-upload-token-secret";

/**
 * Builds a small PNG with valid chunk checksums for upload tests.
 * @return {Buffer} One-pixel PNG file
 */
function createPng(): Buffer {
  const crc32 = (bytes: Buffer): number => {
    let crc = 0xffffffff;
    for (const byte of bytes) {
      crc ^= byte;
      for (let bit = 0; bit < 8; bit += 1) {
        crc = crc & 1 ? 0xedb88320 ^ (crc >>> 1) : crc >>> 1;
      }
    }
    return (crc ^ 0xffffffff) >>> 0;
  };
  const chunk = (type: string, data: Buffer): Buffer => {
    const typeBytes = Buffer.from(type, "ascii");
    const length = Buffer.alloc(4);
    length.writeUInt32BE(data.length);
    const checksum = Buffer.alloc(4);
    checksum.writeUInt32BE(crc32(Buffer.concat([typeBytes, data])));
    return Buffer.concat([length, typeBytes, data, checksum]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(1, 0);
  header.writeUInt32BE(1, 4);
  header[8] = 8;
  header[9] = 6;
  const pixels = deflateSync(Buffer.from([0, 0x11, 0x22, 0x33, 0xff]));
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk("IHDR", header),
    chunk("IDAT", pixels),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}

/**
 * Creates a QR service with fake Firestore and Cloudinary dependencies.
 * @param {object} options Test time and property owner
 * @return {object} Configured upload service and mocked Cloudinary gateway
 */
function makeService(options: {
  now?: () => number;
  propertyOwner?: string;
} = {}) {
  const db = {
    collection: () => ({
      doc: () => ({
        get: async () => ({
          exists: true,
          get: () => options.propertyOwner ?? "landlord-1",
        }),
      }),
    }),
  } as unknown as Firestore;
  const cloudinary: CloudinaryGateway = {
    upload: jest.fn(
      async (
        bytes: Buffer,
        format: string,
        publicId: string,
        folder: string,
      ): Promise<CloudinaryAsset> => ({
        publicId,
        folder,
        resourceType: "image",
        format,
        bytes: bytes.length,
        secureUrl:
          `https://res.cloudinary.com/demo/image/upload/v123/${publicId}.png`,
        createdAt: new Date().toISOString(),
      }),
    ),
    get: jest.fn(async () => null),
    delete: jest.fn(async () => undefined),
  };
  return {
    cloudinary,
    service: createPropertyQrUploadService({
      db,
      tokenSecret,
      uploadUrl: "https://functions.example/uploadPropertyQrImage",
      cloudName: "demo",
      cloudinary,
      now: options.now,
    }),
  };
}

describe("property QR image uploads", () => {
  const png = createPng();

  it(
    "authorizes an owner and stores an image through the Cloudinary gateway",
    async () => {
      const {service, cloudinary} = makeService();
      const permission = await service.prepare("landlord-1", "landlord", {
        propertyId: "property-1",
        format: "png",
        bytes: png.length,
      });

      expect(permission.success).toBe(true);
      expect(permission.uploadUrl).toContain("uploadPropertyQrImage");
      const result = await service.upload(
        permission.uploadToken,
        png,
        "image/png",
      );

      expect(result.secureUrl).toMatch(
        /^https:\/\/res\.cloudinary\.com\/demo\/image\/upload\//,
      );
      expect(cloudinary.upload).toHaveBeenCalledWith(
        png,
        "png",
        expect.any(String),
        "rently/property-qr-codes/landlord-1",
      );
    },
  );

  it(
    "rejects a non-landlord or a landlord who does not own the property",
    async () => {
      const {service} = makeService({propertyOwner: "landlord-2"});
      await expect(
        service.prepare("landlord-1", "tenant", {
          propertyId: "property-1",
          format: "png",
          bytes: png.length,
        }),
      ).rejects.toMatchObject({code: "permission-denied"});
      await expect(
        service.prepare("landlord-1", "landlord", {
          propertyId: "property-1",
          format: "png",
          bytes: png.length,
        }),
      ).rejects.toMatchObject({code: "permission-denied"});
    },
  );

  it(
    "rejects mismatched image data and content types before Cloudinary",
    async () => {
      const {service, cloudinary} = makeService();
      const permission = await service.prepare("landlord-1", "landlord", {
        format: "png",
        bytes: png.length,
      },
      );

      await expect(
        service.upload(permission.uploadToken, png, "image/jpeg"),
      ).rejects.toMatchObject({status: 415});
      expect(cloudinary.upload).not.toHaveBeenCalled();
    });

  it("rejects an expired upload permission", async () => {
    let now = 1_000_000;
    const {service, cloudinary} = makeService({now: () => now});
    const permission = await service.prepare("landlord-1", "landlord", {
      format: "png",
      bytes: png.length,
    });
    now += propertyQrImagePermissionMs + 1;

    await expect(
      service.upload(permission.uploadToken, png, "image/png"),
    ).rejects.toMatchObject({status: 401});
    expect(cloudinary.upload).not.toHaveBeenCalled();
  });
});
