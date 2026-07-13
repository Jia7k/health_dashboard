import Busboy from "busboy";
import { once } from "node:events";
import { finished } from "node:stream/promises";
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
  let parserError = null;

  let parser;
  try {
    parser = Busboy({
      headers: req.headers,
      limits: {
        files: 1,
        fields: 6,
        parts: 7,
        fileSize: MAX_IMAGE_BYTES + 1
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
  parser.on("error", (error) => {
    parserError = parserError ?? error;
  });

  let totalBytes = 0;
  let requestTooLarge = false;

  try {
    for await (const chunk of req) {
      totalBytes += chunk.length;
      if (totalBytes > MAX_REQUEST_BYTES) {
        if (!requestTooLarge) {
          requestTooLarge = true;
          parser.destroy();
          discardChunks(imageChunks);
        }
        continue;
      }
      if (parserError) continue;

      try {
        if (!parser.write(chunk)) await once(parser, "drain");
      } catch (error) {
        parserError = parserError ?? error;
      }
    }

    if (requestTooLarge) {
      await finished(parser, { cleanup: true }).catch(() => {});
      throw requestError("REQUEST_TOO_LARGE");
    }
    if (parserError) {
      parser.destroy();
      await finished(parser, { cleanup: true }).catch(() => {});
      throw parserError;
    }

    parser.end();
    await finished(parser, { cleanup: true });
    if (failureCode) throw requestError(failureCode);
    if (imageCount !== 1) throw requestError();

    const validatedFields = validateMealRequestFields(fields);
    const image = Buffer.concat(imageChunks);
    if (image.length > MAX_IMAGE_BYTES) {
      image.fill(0);
      throw requestError("REQUEST_TOO_LARGE");
    }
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
    discardChunks(imageChunks);
  }
}

function discardChunks(chunks) {
  for (const chunk of chunks) chunk.fill(0);
  chunks.length = 0;
}
