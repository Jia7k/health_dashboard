import Busboy from "busboy";
import { Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import {
  isAcceptedTextField,
  requestError,
  validateMealRequestFields
} from "./request-validation.mjs";

export const MAX_REQUEST_BYTES = Math.floor(2.5 * 1024 * 1024);
export const MAX_IMAGE_BYTES = 2 * 1024 * 1024;

export async function parseMealMultipart(req) {
  const fields = Object.create(null);
  const imageChunks = [];
  let imageCount = 0;
  let failureCode = null;

  let parser;
  try {
    parser = Busboy({
      headers: req.headers,
      limits: {
        files: 1,
        fields: 6,
        parts: 7,
        fileSize: MAX_IMAGE_BYTES
      }
    });
  } catch {
    throw requestError();
  }

  parser.on("field", (name, value, info) => {
    if (!isAcceptedTextField(name)
      || Object.hasOwn(fields, name)
      || info.nameTruncated
      || info.valueTruncated) {
      failureCode = failureCode ?? "INVALID_REQUEST";
      return;
    }
    fields[name] = value;
  });

  parser.on("file", (name, file, info) => {
    imageCount += 1;
    const acceptBytes = name === "image" && info.mimeType === "image/jpeg";
    if (!acceptBytes) failureCode = failureCode ?? "INVALID_REQUEST";

    file.on("limit", () => {
      failureCode = "REQUEST_TOO_LARGE";
    });
    file.on("data", (chunk) => {
      if (acceptBytes) imageChunks.push(chunk);
    });
    file.on("error", () => {
      failureCode = failureCode ?? "INVALID_REQUEST";
    });
  });

  for (const eventName of ["filesLimit", "fieldsLimit", "partsLimit"]) {
    parser.on(eventName, () => {
      failureCode = failureCode ?? "INVALID_REQUEST";
    });
  }

  let totalBytes = 0;
  const requestGuard = new Transform({
    transform(chunk, _encoding, callback) {
      totalBytes += chunk.length;
      if (totalBytes > MAX_REQUEST_BYTES) {
        callback(requestError("REQUEST_TOO_LARGE"));
        return;
      }
      callback(null, chunk);
    }
  });

  try {
    await pipeline(req, requestGuard, parser);
    if (failureCode) throw requestError(failureCode);
    if (imageCount !== 1) throw requestError();

    const validatedFields = validateMealRequestFields(fields);
    const image = Buffer.concat(imageChunks);
    if (image.length < 3 || image[0] !== 0xff || image[1] !== 0xd8 || image[2] !== 0xff) {
      image.fill(0);
      throw requestError();
    }

    return { image, ...validatedFields };
  } catch (error) {
    if (error?.code === "REQUEST_TOO_LARGE") throw error;
    if (failureCode === "REQUEST_TOO_LARGE") throw requestError("REQUEST_TOO_LARGE");
    if (error?.code === "INVALID_REQUEST") throw error;
    throw requestError();
  } finally {
    for (const chunk of imageChunks) chunk.fill(0);
  }
}
