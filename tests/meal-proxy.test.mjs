import test from "node:test";
import assert from "node:assert/strict";
import { EventEmitter, once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer, request as createHttpRequest } from "node:http";
import { Readable } from "node:stream";
import { fileURLToPath } from "node:url";
import { tokenDigest } from "../meal-proxy/lib/auth.mjs";
import { createMealEstimateHandler } from "../meal-proxy/lib/handler.mjs";
import { createOpenAIMealAnalyzer } from "../meal-proxy/lib/openai-client.mjs";
import { mealEstimateOpenAIJsonSchema } from "../meal-proxy/lib/meal-schema.mjs";
import { MAX_IMAGE_BYTES } from "../meal-proxy/lib/multipart.mjs";
import vercelMealEstimateHandler, {
  createMealEstimateApiHandler
} from "../meal-proxy/api/meal-estimate.mjs";

const ACCESS_TOKEN = "test-access-token-with-enough-entropy";
const REQUEST_ID = "6f14d0fe-3c0e-4a22-bac2-a79ce17d4311";
const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46]);
const DEFAULT_FIELDS = {
  note: "Chicken rice with cucumber",
  locale: "en-SG",
  timeZone: "Asia/Singapore",
  mealTimestamp: "2026-07-14T12:30:00+08:00",
  requestId: REQUEST_ID
};

function validEstimate() {
  return {
    schemaVersion: 1,
    requestId: REQUEST_ID,
    mealName: "Chicken rice",
    items: [{
      name: "Chicken rice",
      portionDescription: "One plate",
      calories: { lower: 400, best: 500, upper: 600 },
      proteinGrams: 25,
      carbohydrateGrams: 65,
      fatGrams: 15,
      fibreGrams: 3,
      assumptions: []
    }],
    totals: {
      calories: { lower: 400, best: 500, upper: 600 },
      proteinGrams: 25,
      carbohydrateGrams: 65,
      fatGrams: 15,
      fibreGrams: 3
    },
    confidence: "medium",
    confidenceReasons: ["Portion is visible"],
    assumptions: [],
    clarification: null,
    warnings: []
  };
}

function multipart({ fields = DEFAULT_FIELDS, files = [imageFile()], boundary = "meal-boundary" } = {}) {
  const chunks = [];
  for (const [name, value] of Object.entries(fields)) {
    chunks.push(Buffer.from(
      `--${boundary}\r\nContent-Disposition: form-data; name="${name}"\r\n\r\n${value}\r\n`
    ));
  }
  for (const file of files) {
    chunks.push(Buffer.from(
      `--${boundary}\r\nContent-Disposition: form-data; name="${file.fieldName}"; filename="${file.filename}"\r\n`
      + `Content-Type: ${file.mimeType}\r\n\r\n`
    ));
    chunks.push(file.bytes, Buffer.from("\r\n"));
  }
  chunks.push(Buffer.from(`--${boundary}--\r\n`));
  return {
    body: Buffer.concat(chunks),
    contentType: `multipart/form-data; boundary=${boundary}`
  };
}

function imageFile(overrides = {}) {
  return {
    fieldName: "image",
    filename: "private-meal-name.jpg",
    mimeType: "image/jpeg",
    bytes: JPEG,
    ...overrides
  };
}

function request(options = {}) {
  const {
    method = "POST",
    payload,
    headers = {}
  } = options;
  const authorization = Object.hasOwn(options, "authorization")
    ? options.authorization
    : `Bearer ${ACCESS_TOKEN}`;
  const selectedPayload = payload ?? multipart();
  const req = Readable.from(selectedPayload.body);
  req.method = method;
  req.headers = {
    "content-type": selectedPayload.contentType,
    "content-length": String(selectedPayload.body.length),
    ...headers
  };
  if (authorization !== undefined) req.headers.authorization = authorization;
  return req;
}

function response({ closeOnEnd = false } = {}) {
  const headers = new Map();
  const res = new EventEmitter();
  return Object.assign(res, {
    statusCode: 200,
    body: "",
    closed: false,
    destroyed: false,
    endCalls: 0,
    finished: false,
    writableEnded: false,
    writableFinished: false,
    setHeader(name, value) {
      headers.set(name.toLowerCase(), String(value));
    },
    getHeader(name) {
      return headers.get(name.toLowerCase());
    },
    end(chunk = "") {
      this.endCalls += 1;
      this.body += Buffer.isBuffer(chunk) ? chunk.toString("utf8") : String(chunk);
      this.finished = true;
      this.writableEnded = true;
      this.writableFinished = true;
      this.emit("finish");
      if (closeOnEnd) {
        this.closed = true;
        this.destroyed = true;
        this.emit("close");
      }
    }
  });
}

function sendHttpRequest(port, payload) {
  return new Promise((resolve, reject) => {
    const clientRequest = createHttpRequest({
      host: "127.0.0.1",
      port,
      method: "POST",
      path: "/api/meal-estimate",
      agent: false,
      headers: {
        authorization: `Bearer ${ACCESS_TOKEN}`,
        "content-type": payload.contentType,
        "content-length": String(payload.body.length),
        connection: "close"
      }
    }, (res) => {
      const chunks = [];
      res.on("data", (chunk) => chunks.push(chunk));
      res.on("end", () => {
        resolve({
          statusCode: res.statusCode,
          headers: res.headers,
          body: Buffer.concat(chunks).toString("utf8")
        });
      });
    });
    clientRequest.on("error", reject);
    clientRequest.setTimeout(2_000, () => {
      clientRequest.destroy(new Error("timed out waiting for the meal proxy response"));
    });

    let offset = 0;
    const writeNextChunk = () => {
      if (offset === payload.body.length) {
        clientRequest.end();
        return;
      }
      const end = Math.min(offset + 16_384, payload.body.length);
      const canContinue = clientRequest.write(payload.body.subarray(offset, end));
      offset = end;
      if (canContinue) setTimeout(writeNextChunk, 1);
      else clientRequest.once("drain", () => setTimeout(writeNextChunk, 1));
    };
    writeNextChunk();
  });
}

function dependencies(overrides = {}) {
  return {
    env: {
      APP_ACCESS_TOKEN: ACCESS_TOKEN,
      OPENAI_MODEL: "test-meal-model"
    },
    analyze: async () => validEstimate(),
    logger: { info() {} },
    now: () => 1_000,
    ...overrides
  };
}

async function invoke(options = {}, dependencyOverrides = {}) {
  const res = response();
  const handler = createMealEstimateHandler(dependencies(dependencyOverrides));
  await handler(request(options), res);
  assert.equal(res.getHeader("cache-control"), "no-store");
  return { res, json: JSON.parse(res.body) };
}

function assertError(result, status, code) {
  assert.equal(result.res.statusCode, status);
  assert.equal(result.json.schemaVersion, 1);
  assert.equal(result.json.error.code, code);
  assert.deepEqual(Object.keys(result.json).sort(), ["error", "schemaVersion"]);
  assert.deepEqual(Object.keys(result.json.error).sort(), ["code", "message"]);
}

function analyzerInput(overrides = {}) {
  return {
    image: Buffer.from(JPEG),
    ...DEFAULT_FIELDS,
    ...overrides
  };
}

function modelResponse(overrides = {}) {
  const estimate = validEstimate();
  Object.assign(estimate, overrides);
  return { output: [], output_text: JSON.stringify(estimate) };
}

function fakeOpenAIClient(...steps) {
  const calls = [];
  return {
    calls,
    client: {
      responses: {
        async create(requestBody, requestOptions) {
          calls.push({ requestBody, requestOptions });
          const step = steps.shift();
          if (typeof step === "function") {
            return step(requestBody, requestOptions, calls.length);
          }
          if (step instanceof Error) throw step;
          return step;
        }
      }
    }
  };
}

function upstreamError({ status, retryAfter } = {}) {
  const error = new Error("private upstream exception detail");
  error.body = "private upstream response body";
  if (status !== undefined) error.status = status;
  if (retryAfter !== undefined) {
    error.headers = new Headers({ "retry-after": String(retryAfter) });
  }
  return error;
}

class APIConnectionError extends Error {}

function apiConnectionError() {
  return new APIConnectionError("private SDK connection detail");
}

function nestedNetworkError(code = "ECONNRESET") {
  const cause = new Error("private nested network detail");
  cause.code = code;
  return new Error("private connection wrapper detail", { cause });
}

async function captureError(operation) {
  let caught;
  try {
    await operation();
  } catch (error) {
    caught = error;
  }
  assert.ok(caught, "expected operation to reject");
  return caught;
}

test("only POST is allowed and every response disables caching", async () => {
  const result = await invoke({ method: "GET" });
  assertError(result, 405, "METHOD_NOT_ALLOWED");
  assert.equal(result.res.getHeader("allow"), "POST");
});

test("missing, malformed, and incorrect bearer tokens are indistinguishable", async () => {
  let analyzerCalls = 0;
  const analyze = async () => {
    analyzerCalls += 1;
    return validEstimate();
  };
  const attempts = [undefined, "Basic abc", "Bearer wrong-token"];
  const bodies = [];

  for (const authorization of attempts) {
    const result = await invoke({ authorization }, { analyze });
    assertError(result, 401, "AUTH_REQUIRED");
    bodies.push(result.res.body);
  }

  assert.equal(new Set(bodies).size, 1);
  assert.equal(analyzerCalls, 0);
});

test("secret comparison hashes tokens to equal-length buffers and uses timingSafeEqual", async () => {
  assert.equal(tokenDigest("short").length, tokenDigest("a much longer token").length);
  const sourcePath = fileURLToPath(new URL("../meal-proxy/lib/auth.mjs", import.meta.url));
  const source = await readFile(sourcePath, "utf8");
  assert.match(source, /timingSafeEqual\s*\(/);
});

test("non-multipart content is rejected before analysis", async () => {
  let analyzerCalls = 0;
  const payload = { body: Buffer.from("{}"), contentType: "application/json" };
  const result = await invoke({ payload }, { analyze: async () => { analyzerCalls += 1; } });
  assertError(result, 415, "INVALID_CONTENT_TYPE");
  assert.equal(analyzerCalls, 0);
});

test("invalid image counts, MIME, magic bytes, and size are rejected before analysis", async () => {
  let analyzerCalls = 0;
  const analyze = async () => { analyzerCalls += 1; };
  const cases = [
    { payload: multipart({ files: [] }), status: 400, code: "INVALID_REQUEST" },
    { payload: multipart({ files: [imageFile(), imageFile({ filename: "second.jpg" })] }), status: 400, code: "INVALID_REQUEST" },
    { payload: multipart({ files: [imageFile({ mimeType: "image/png" })] }), status: 400, code: "INVALID_REQUEST" },
    { payload: multipart({ files: [imageFile({ bytes: Buffer.from("not-a-jpeg") })] }), status: 400, code: "INVALID_REQUEST" },
    { payload: multipart({ files: [imageFile({ bytes: Buffer.concat([JPEG, Buffer.alloc((2 * 1024 * 1024) + 1)]) })] }), status: 413, code: "REQUEST_TOO_LARGE" },
    { payload: multipart({ fields: { ...DEFAULT_FIELDS, note: "x".repeat((2.5 * 1024 * 1024) + 1) } }), status: 413, code: "REQUEST_TOO_LARGE" }
  ];

  for (const candidate of cases) {
    const result = await invoke({ payload: candidate.payload }, { analyze });
    assertError(result, candidate.status, candidate.code);
  }

  assert.equal(analyzerCalls, 0);
});

test("a JPEG exactly at the 2 MiB image boundary is accepted and cleared", async () => {
  const boundaryImage = Buffer.concat([
    JPEG,
    Buffer.alloc(MAX_IMAGE_BYTES - JPEG.length, 0x5a)
  ]);
  let analyzerCalls = 0;
  let imageReference;
  const result = await invoke({
    payload: multipart({ files: [imageFile({ bytes: boundaryImage })] })
  }, {
    analyze: async (input) => {
      analyzerCalls += 1;
      imageReference = input.image;
      assert.equal(input.image.length, MAX_IMAGE_BYTES);
      assert.deepEqual(input.image.subarray(0, JPEG.length), JPEG);
      return validEstimate();
    }
  });

  assert.equal(result.res.statusCode, 200);
  assert.equal(analyzerCalls, 1);
  assert.ok(imageReference.every((byte) => byte === 0));
});

test("an oversized multipart request receives a stable JSON 413 over real HTTP", async () => {
  let analyzerCalls = 0;
  const requestDestroyErrors = [];
  const handler = createMealEstimateHandler(dependencies({
    analyze: async () => {
      analyzerCalls += 1;
      return validEstimate();
    }
  }));
  const server = createServer((req, res) => {
    const destroy = req.destroy;
    req.destroy = function trackedDestroy(...args) {
      if (args[0]) requestDestroyErrors.push(args[0]);
      return destroy.apply(this, args);
    };
    void handler(req, res);
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");

  try {
    const payload = multipart({
      fields: { ...DEFAULT_FIELDS, note: "x".repeat(4 * 1024 * 1024) }
    });
    const result = await sendHttpRequest(server.address().port, payload);
    const body = JSON.parse(result.body);

    assert.equal(result.statusCode, 413);
    assert.equal(result.headers["cache-control"], "no-store");
    assert.equal(body.schemaVersion, 1);
    assert.deepEqual(body.error, {
      code: "REQUEST_TOO_LARGE",
      message: "The meal request is too large."
    });
    assert.equal(analyzerCalls, 0);
    assert.deepEqual(requestDestroyErrors, []);
  } finally {
    await new Promise((resolve, reject) => {
      server.close((error) => error ? reject(error) : resolve());
    });
  }
});

test("unknown, repeated, and non-image file fields are rejected", async () => {
  const repeatedBoundary = "repeated-field-boundary";
  const repeated = multipart({ boundary: repeatedBoundary });
  const repeatedField = Buffer.from(
    `--${repeatedBoundary}\r\nContent-Disposition: form-data; name="locale"\r\n\r\nen-US\r\n`
  );
  const repeatedPayload = {
    body: Buffer.concat([
      repeated.body.subarray(0, repeated.body.length - (`--${repeatedBoundary}--\r\n`).length),
      repeatedField,
      Buffer.from(`--${repeatedBoundary}--\r\n`)
    ]),
    contentType: repeated.contentType
  };
  const cases = [
    multipart({ fields: { ...DEFAULT_FIELDS, secretPrompt: "do not accept" } }),
    repeatedPayload,
    multipart({ files: [imageFile({ fieldName: "photo" })] })
  ];

  for (const payload of cases) {
    const result = await invoke({ payload });
    assertError(result, 400, "INVALID_REQUEST");
  }
});

test("invalid note, locale, time zone, timestamp, and UUID fields are rejected", async () => {
  const invalidFields = [
    { ...DEFAULT_FIELDS, note: "n".repeat(501) },
    { ...DEFAULT_FIELDS, locale: "not_a_locale" },
    { ...DEFAULT_FIELDS, timeZone: "Mars/Olympus" },
    { ...DEFAULT_FIELDS, mealTimestamp: "2026-02-30T12:30:00+08:00" },
    { ...DEFAULT_FIELDS, requestId: "not-a-uuid" }
  ];
  let analyzerCalls = 0;

  for (const fields of invalidFields) {
    const result = await invoke({ payload: multipart({ fields }) }, {
      analyze: async () => { analyzerCalls += 1; }
    });
    assertError(result, 400, "INVALID_REQUEST");
  }

  assert.equal(analyzerCalls, 0);
});

test("accepted requests pass only allow-listed fields to the analyzer and clear image bytes", async () => {
  let analyzerKeys;
  let imageReference;
  let analyzerSignal;
  const result = await invoke({}, {
    analyze: async (input) => {
      analyzerKeys = Object.keys(input).sort();
      imageReference = input.image;
      analyzerSignal = input.signal;
      assert.deepEqual(input.image, JPEG);
      assert.equal(input.requestId, REQUEST_ID);
      return validEstimate();
    }
  });

  assert.equal(result.res.statusCode, 200);
  assert.deepEqual(result.json, validEstimate());
  assert.deepEqual(analyzerKeys, ["image", "locale", "mealTimestamp", "note", "requestId", "signal", "timeZone"]);
  assert.ok(analyzerSignal instanceof AbortSignal);
  assert.equal(analyzerSignal.aborted, false);
  assert.ok(imageReference.every((byte) => byte === 0));
});

test("req.aborted aborts the exact analyzer signal and clears image bytes", async () => {
  const req = request();
  const res = response();
  let analyzerSignal;
  let imageReference;
  let rejectAnalysis;
  let abortEvents = 0;
  let signalAnalyzerStarted;
  const analyzerStarted = new Promise((resolve) => {
    signalAnalyzerStarted = resolve;
  });
  const handler = createMealEstimateHandler(dependencies({
    analyze: (input) => {
      analyzerSignal = input.signal;
      imageReference = input.image;
      signalAnalyzerStarted();
      return new Promise((resolve, reject) => {
        rejectAnalysis = reject;
        input.signal?.addEventListener("abort", () => {
          abortEvents += 1;
          const error = new Error("request cancelled");
          error.code = "UPSTREAM_TIMEOUT";
          reject(error);
        }, { once: true });
      });
    }
  }));

  const pending = handler(req, res);
  await analyzerStarted;
  req.aborted = true;
  req.emit("aborted");
  if (!analyzerSignal?.aborted) {
    const error = new Error("release analyzer after missing request cancellation");
    error.code = "UPSTREAM_TIMEOUT";
    rejectAnalysis(error);
  }
  await pending;

  assert.equal(res.endCalls, 0);
  assert.equal(res.body, "");
  assert.ok(analyzerSignal instanceof AbortSignal);
  assert.equal(analyzerSignal.aborted, true);
  assert.equal(abortEvents, 1);
  assert.ok(imageReference.every((byte) => byte === 0));
  assert.equal(req.listenerCount("aborted"), 0);
  assert.equal(res.listenerCount("close"), 0);
});

test("a premature res.close aborts analysis without writing to the closed response", async () => {
  const req = request();
  const res = response();
  const records = [];
  let analyzerSignal;
  let imageReference;
  let rejectAnalysis;
  let abortEvents = 0;
  let signalAnalyzerStarted;
  const analyzerStarted = new Promise((resolve) => {
    signalAnalyzerStarted = resolve;
  });
  const handler = createMealEstimateHandler(dependencies({
    analyze: (input) => {
      analyzerSignal = input.signal;
      imageReference = input.image;
      signalAnalyzerStarted();
      return new Promise((resolve, reject) => {
        rejectAnalysis = reject;
        input.signal?.addEventListener("abort", () => {
          abortEvents += 1;
          const error = new Error("response closed");
          error.code = "UPSTREAM_TIMEOUT";
          reject(error);
        }, { once: true });
      });
    },
    logger: { info(record) { records.push(record); } }
  }));

  const pending = handler(req, res);
  await analyzerStarted;
  res.closed = true;
  res.destroyed = true;
  res.emit("close");
  if (!analyzerSignal?.aborted) {
    const error = new Error("release analyzer after missing response cancellation");
    error.code = "UPSTREAM_TIMEOUT";
    rejectAnalysis(error);
  }
  await pending;

  assert.equal(res.endCalls, 0);
  assert.equal(res.body, "");
  assert.ok(analyzerSignal instanceof AbortSignal);
  assert.equal(analyzerSignal.aborted, true);
  assert.equal(abortEvents, 1);
  assert.ok(imageReference.every((byte) => byte === 0));
  assert.equal(req.listenerCount("aborted"), 0);
  assert.equal(res.listenerCount("close"), 0);
  assert.equal(records.length, 1);
  assert.deepEqual(Object.keys(records[0]).sort(), [
    "latencyMs",
    "modelIdentifier",
    "requestId",
    "responseBytes",
    "status"
  ]);
});

test("a normal completed response close does not cancel analysis and removes listeners", async () => {
  const req = request();
  const res = response({ closeOnEnd: true });
  let analyzerSignal;
  const handler = createMealEstimateHandler(dependencies({
    analyze: async (input) => {
      analyzerSignal = input.signal;
      return validEstimate();
    }
  }));

  await handler(req, res);

  assert.equal(res.statusCode, 200);
  assert.equal(res.endCalls, 1);
  assert.ok(analyzerSignal instanceof AbortSignal);
  assert.equal(analyzerSignal.aborted, false);
  assert.equal(req.listenerCount("aborted"), 0);
  assert.equal(res.listenerCount("close"), 0);
});

test("response setup failures still remove request lifecycle listeners", async () => {
  const req = request();
  const res = response();
  res.setHeader = () => {
    throw new Error("response setup failed");
  };
  const handler = createMealEstimateHandler(dependencies());

  await assert.rejects(handler(req, res), /response setup failed/);

  assert.equal(req.listenerCount("aborted"), 0);
  assert.equal(res.listenerCount("close"), 0);
});

test("unexpected errors return a generic internal error without stack details", async () => {
  const result = await invoke({}, {
    analyze: async () => {
      throw new Error("sensitive model text from stack");
    }
  });

  assertError(result, 500, "INTERNAL_ERROR");
  assert.doesNotMatch(result.res.body, /sensitive model text|\.mjs:\d+/i);
});

test("rate-limit errors expose only a bounded retry delay", async () => {
  const result = await invoke({}, {
    analyze: async () => {
      const error = new Error("private upstream detail");
      error.code = "RATE_LIMITED";
      error.retryAfterSeconds = 17;
      throw error;
    }
  });

  assert.equal(result.res.statusCode, 429);
  assert.deepEqual(Object.keys(result.json.error).sort(), ["code", "message", "retryAfterSeconds"]);
  assert.equal(result.json.error.code, "RATE_LIMITED");
  assert.equal(result.json.error.retryAfterSeconds, 17);
  assert.doesNotMatch(result.res.body, /private upstream detail/);
});

test("logs contain exactly the operational allow-list and no request content", async () => {
  const records = [];
  const times = [1_000, 1_025];
  const result = await invoke({}, {
    logger: { info(record) { records.push(record); } },
    now: () => times.shift()
  });

  assert.equal(result.res.statusCode, 200);
  assert.equal(records.length, 1);
  assert.deepEqual(Object.keys(records[0]).sort(), [
    "latencyMs",
    "modelIdentifier",
    "requestId",
    "responseBytes",
    "status"
  ]);
  assert.deepEqual(records[0], {
    requestId: REQUEST_ID,
    status: 200,
    latencyMs: 25,
    responseBytes: Buffer.byteLength(result.res.body),
    modelIdentifier: "test-meal-model"
  });
  const serialized = JSON.stringify(records);
  assert.doesNotMatch(serialized, /Chicken rice with cucumber|private-meal-name|test-access-token|JFIF/);
});

test("the Vercel adapter is importable", () => {
  assert.equal(typeof vercelMealEstimateHandler, "function");
});

test("OpenAI sends the exact stateless structured vision request", async () => {
  const fake = fakeOpenAIClient(modelResponse());
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "configured-meal-model",
    timeoutMs: 1_000,
    sleep: async () => assert.fail("success must not sleep")
  });

  await analyze(analyzerInput());

  assert.equal(fake.calls.length, 1);
  const { requestBody, requestOptions } = fake.calls[0];
  assert.deepEqual(Object.keys(requestBody).sort(), [
    "input",
    "instructions",
    "model",
    "prompt_cache_options",
    "store",
    "text"
  ]);
  assert.equal(requestBody.model, "configured-meal-model");
  assert.equal(requestBody.store, false);
  assert.deepEqual(requestBody.prompt_cache_options, { mode: "explicit" });
  assert.doesNotMatch(JSON.stringify(requestBody), /prompt_cache_breakpoint/);
  assert.match(requestBody.instructions, /hidden ingredients/i);
  assert.match(requestBody.instructions, /measurement claims/i);
  assert.match(requestBody.instructions, /medical advice/i);
  assert.match(requestBody.instructions, /auto-confirm/i);
  assert.deepEqual(requestBody.text, {
    format: {
      type: "json_schema",
      name: "meal_estimate",
      strict: true,
      schema: mealEstimateOpenAIJsonSchema
    }
  });
  assert.deepEqual(requestBody.input, [{
    role: "user",
    content: [{
      type: "input_text",
      text: JSON.stringify({
        note: DEFAULT_FIELDS.note,
        locale: DEFAULT_FIELDS.locale,
        timeZone: DEFAULT_FIELDS.timeZone,
        mealTimestamp: DEFAULT_FIELDS.mealTimestamp,
        requestId: REQUEST_ID
      })
    }, {
      type: "input_image",
      image_url: `data:image/jpeg;base64,${JPEG.toString("base64")}`,
      detail: "high"
    }]
  }]);
  assert.ok(requestOptions.signal instanceof AbortSignal);
  assert.equal(requestOptions.maxRetries, 0);
  assert.deepEqual(Object.keys(requestOptions).sort(), ["maxRetries", "signal"]);
  for (const forbidden of [
    "tools",
    "web_search",
    "files",
    "conversation",
    "previous_response_id",
    "background"
  ]) {
    assert.equal(Object.hasOwn(requestBody, forbidden), false);
  }
});

test("OpenAI success overwrites request ID and recomputes totals", async () => {
  const fake = fakeOpenAIClient(modelResponse({
    requestId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
    totals: {
      calories: { lower: 1, best: 1, upper: 1 },
      proteinGrams: 0,
      carbohydrateGrams: 0,
      fatGrams: 0,
      fibreGrams: 0
    }
  }));
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000
  });

  const result = await analyze(analyzerInput());

  assert.equal(result.requestId, REQUEST_ID);
  assert.deepEqual(result.totals, validEstimate().totals);
  assert.equal(fake.calls.length, 1);
});

test("OpenAI refusal is rejected before parsing and is never serialized", async () => {
  const fake = fakeOpenAIClient({
    output: [{
      type: "message",
      content: [{ type: "refusal", refusal: "private refusal text" }]
    }],
    output_text: JSON.stringify(validEstimate())
  });
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "ANALYSIS_REFUSED");
  assert.equal(fake.calls.length, 1);
  assert.doesNotMatch(JSON.stringify(error), /private refusal text/);
});

test("OpenAI empty output is invalid even when nested output text exists", async () => {
  const fake = fakeOpenAIClient({
    output: [{
      type: "message",
      content: [{ type: "output_text", text: JSON.stringify(validEstimate()) }]
    }],
    output_text: ""
  });
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "INVALID_MODEL_OUTPUT");
  assert.equal(fake.calls.length, 1);
});

test("OpenAI invalid JSON is rejected without retry", async () => {
  const fake = fakeOpenAIClient({ output: [], output_text: "{not-json" });
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "INVALID_MODEL_OUTPUT");
  assert.equal(fake.calls.length, 1);
});

test("OpenAI schema-invalid output is rejected without retry", async () => {
  const fake = fakeOpenAIClient({
    output: [],
    output_text: JSON.stringify({ schemaVersion: 1 })
  });
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "INVALID_MODEL_OUTPUT");
  assert.equal(fake.calls.length, 1);
});

test("OpenAI retries recognized SDK and nested Node connection failures once", async () => {
  for (const connectionFailure of [apiConnectionError(), nestedNetworkError()]) {
    const delays = [];
    const fake = fakeOpenAIClient(connectionFailure, modelResponse());
    const analyze = createOpenAIMealAnalyzer({
      client: fake.client,
      model: "test-model",
      timeoutMs: 1_000,
      sleep: async (milliseconds) => delays.push(milliseconds)
    });

    const result = await analyze(analyzerInput());

    assert.equal(result.requestId, REQUEST_ID);
    assert.equal(fake.calls.length, 2);
    assert.deepEqual(delays, [250]);
    assert.equal(fake.calls[0].requestOptions.signal, fake.calls[1].requestOptions.signal);
  }
});

test("OpenAI does not retry a plain status-less programming error", async () => {
  let sleepCalls = 0;
  const fake = fakeOpenAIClient(upstreamError(), modelResponse());
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000,
    sleep: async () => { sleepCalls += 1; }
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "UPSTREAM_UNAVAILABLE");
  assert.equal(fake.calls.length, 1);
  assert.equal(sleepCalls, 0);
});

test("OpenAI maps retry-exhausted transport failures to unavailable", async () => {
  const fake = fakeOpenAIClient(apiConnectionError(), nestedNetworkError());
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000,
    sleep: async () => {}
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "UPSTREAM_UNAVAILABLE");
  assert.equal(fake.calls.length, 2);
  assert.doesNotMatch(JSON.stringify(error), /private upstream/i);
});

test("OpenAI retries 500 once and never makes a third call", async () => {
  const delays = [];
  const fake = fakeOpenAIClient(
    upstreamError({ status: 500 }),
    upstreamError({ status: 500 })
  );
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000,
    sleep: async (milliseconds) => delays.push(milliseconds)
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "UPSTREAM_UNAVAILABLE");
  assert.equal(fake.calls.length, 2);
  assert.deepEqual(delays, [250]);
});

test("OpenAI does not retry 400, 401, or 403", async () => {
  for (const status of [400, 401, 403]) {
    const fake = fakeOpenAIClient(upstreamError({ status }));
    const analyze = createOpenAIMealAnalyzer({
      client: fake.client,
      model: "test-model",
      timeoutMs: 1_000,
      sleep: async () => assert.fail(`${status} must not retry`)
    });

    const error = await captureError(() => analyze(analyzerInput()));

    assert.equal(error.code, "UPSTREAM_UNAVAILABLE");
    assert.equal(fake.calls.length, 1);
  }
});

test("OpenAI maps 429 without retry and bounds Retry-After", async () => {
  const fake = fakeOpenAIClient(upstreamError({ status: 429, retryAfter: 7_200 }));
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000,
    sleep: async () => assert.fail("429 must not retry")
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "RATE_LIMITED");
  assert.equal(error.retryAfterSeconds, 3_600);
  assert.equal(fake.calls.length, 1);
  assert.doesNotMatch(JSON.stringify(error), /private upstream/i);
});

test("OpenAI timeout aborts the active request without retry", async () => {
  const fake = fakeOpenAIClient((requestBody, requestOptions) => new Promise((resolve, reject) => {
    requestOptions.signal.addEventListener("abort", () => {
      const error = new Error("private timeout detail");
      error.name = "AbortError";
      reject(error);
    }, { once: true });
  }));
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 10,
    sleep: async () => assert.fail("timeout must not retry")
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "UPSTREAM_TIMEOUT");
  assert.equal(fake.calls.length, 1);
});

test("OpenAI links a caller AbortSignal to the active production request", async () => {
  const external = new AbortController();
  let requestSignal;
  const fake = fakeOpenAIClient((requestBody, requestOptions) => new Promise((resolve, reject) => {
    requestSignal = requestOptions.signal;
    requestOptions.signal.addEventListener("abort", () => {
      const error = new Error("private cancellation detail");
      error.name = "AbortError";
      reject(error);
    }, { once: true });
  }));
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 10_000,
    sleep: async () => assert.fail("caller abort must not retry")
  });

  const pending = captureError(() => analyze({ ...analyzerInput(), signal: external.signal }));
  await Promise.resolve();
  external.abort();
  const error = await Promise.race([
    pending,
    new Promise((resolve, reject) => setTimeout(() => reject(new Error("caller abort was not forwarded")), 50))
  ]);

  assert.equal(error.code, "UPSTREAM_TIMEOUT");
  assert.equal(fake.calls.length, 1);
  assert.notEqual(requestSignal, external.signal);
  assert.equal(requestSignal.aborted, true);
});

test("OpenAI abort errors map to timeout without retry", async () => {
  const abortError = new Error("private abort detail");
  abortError.name = "AbortError";
  const fake = fakeOpenAIClient(abortError);
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 1_000,
    sleep: async () => assert.fail("abort must not retry")
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "UPSTREAM_TIMEOUT");
  assert.equal(fake.calls.length, 1);
});

test("OpenAI retry delay shares the overall timeout", async () => {
  const fake = fakeOpenAIClient(apiConnectionError());
  const analyze = createOpenAIMealAnalyzer({
    client: fake.client,
    model: "test-model",
    timeoutMs: 10,
    sleep: (milliseconds, signal) => new Promise((resolve, reject) => {
      signal.addEventListener("abort", () => {
        const error = new Error("private sleep abort detail");
        error.name = "AbortError";
        reject(error);
      }, { once: true });
    })
  });

  const error = await captureError(() => analyze(analyzerInput()));

  assert.equal(error.code, "UPSTREAM_TIMEOUT");
  assert.equal(fake.calls.length, 1);
});

test("OpenAI production analyzer fails closed without both explicit trimmed credentials", async () => {
  let unavailableClientConstructions = 0;
  const unavailableHandler = createMealEstimateApiHandler({
    env: { APP_ACCESS_TOKEN: ACCESS_TOKEN },
    createClient: () => {
      unavailableClientConstructions += 1;
      throw new Error("unconfigured API must not construct OpenAI");
    },
    logger: { info() {} },
    now: () => 1_000
  });
  const unavailableResponse = response();
  await unavailableHandler(request(), unavailableResponse);
  assert.equal(unavailableResponse.statusCode, 503);
  assert.equal(JSON.parse(unavailableResponse.body).error.code, "UPSTREAM_UNAVAILABLE");
  assert.equal(unavailableClientConstructions, 0);

  for (const env of [
    { APP_ACCESS_TOKEN: ACCESS_TOKEN, OPENAI_API_KEY: "unit-test-configuration" },
    { APP_ACCESS_TOKEN: ACCESS_TOKEN, OPENAI_API_KEY: "unit-test-configuration", OPENAI_MODEL: "   " },
    { APP_ACCESS_TOKEN: ACCESS_TOKEN, OPENAI_MODEL: "environment-meal-model" }
  ]) {
    const handler = createMealEstimateApiHandler({
      env,
      createClient: () => {
        unavailableClientConstructions += 1;
        throw new Error("unconfigured API must not construct OpenAI");
      },
      logger: { info() {} },
      now: () => 1_000
    });
    const result = response();
    await handler(request(), result);
    assert.equal(result.statusCode, 503);
    assert.equal(JSON.parse(result.body).error.code, "UPSTREAM_UNAVAILABLE");
  }
  assert.equal(unavailableClientConstructions, 0);

  const configuredFake = fakeOpenAIClient(modelResponse());
  const clientOptions = [];
  const configuredHandler = createMealEstimateApiHandler({
    env: {
      APP_ACCESS_TOKEN: ACCESS_TOKEN,
      OPENAI_API_KEY: " unit-test-configuration ",
      OPENAI_MODEL: " environment-meal-model "
    },
    createClient: (options) => {
      clientOptions.push(options);
      return configuredFake.client;
    },
    logger: { info() {} },
    now: () => 1_000
  });
  const configuredResponse = response();
  await configuredHandler(request(), configuredResponse);

  assert.equal(configuredResponse.statusCode, 200);
  assert.equal(configuredFake.calls.length, 1);
  assert.equal(configuredFake.calls[0].requestBody.model, "environment-meal-model");
  assert.deepEqual(clientOptions, [{
    apiKey: "unit-test-configuration",
    maxRetries: 0,
    logLevel: "off"
  }]);

  const customModelFake = fakeOpenAIClient(modelResponse());
  const customModelHandler = createMealEstimateApiHandler({
    env: {
      APP_ACCESS_TOKEN: ACCESS_TOKEN,
      OPENAI_API_KEY: "unit-test-configuration",
      OPENAI_MODEL: "verbatim-explicit-model"
    },
    client: customModelFake.client,
    logger: { info() {} },
    now: () => 1_000
  });
  const customModelResponse = response();
  await customModelHandler(request(), customModelResponse);

  assert.equal(customModelResponse.statusCode, 200);
  assert.equal(customModelFake.calls.length, 1);
  assert.equal(customModelFake.calls[0].requestBody.model, "verbatim-explicit-model");
});
