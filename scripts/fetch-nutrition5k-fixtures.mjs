import { createHash } from "node:crypto";
import { createReadStream, createWriteStream } from "node:fs";
import {
  mkdir,
  readFile,
  rename,
  rm,
  stat
} from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { pipeline } from "node:stream/promises";
import { Readable, Transform } from "node:stream";

const SOURCE_REVISION = "c1f80d7227568cd2e3e8dd6ea214f6b08d5cccf1";
const OFFICIAL_HOST = "storage.googleapis.com";
const MAX_DOWNLOAD_BYTES = 8 * 1024 * 1024;
const REQUEST_TIMEOUT_MS = 30_000;
const MAX_REDIRECTS = 3;
const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const DEFAULT_DESTINATION = join(ROOT, "tests/fixtures/meal-evaluation/images");
const DEFAULT_MANIFEST_PATH = join(ROOT, "tests/fixtures/meal-evaluation/nutrition5k-manifest.json");
const SINGAPORE_REVIEW_DISHES = [
  "mixed rice",
  "chicken rice",
  "laksa",
  "nasi lemak",
  "roti prata",
  "bak chor mee",
  "biryani",
  "fish soup"
];
const EXPECTED_METADATA_SOURCES = [
  {
    objectPath: "metadata/dish_metadata_cafe1.csv",
    generation: "1623822481670671",
    size: 2_206_282,
    sha256: "881df31f27c2343d0ce219964527e0796f6ddadd60701ce6840fa801e8c2a960"
  },
  {
    objectPath: "metadata/dish_metadata_cafe2.csv",
    generation: "1623822481309779",
    size: 101_817,
    sha256: "ef9f800d7b9c2e7e9a9e7cda5cbb4cfe51c760a8c1af4c05786ccf051bf5d77d"
  },
  {
    objectPath: "dish_ids/splits/rgb_test_ids.txt",
    generation: "1623822481321743",
    size: 11_344,
    sha256: "560ff0eedb1a2027c21f5da3a4c38a53fa201c87d108e76b11cceaa1d956ac8e"
  }
];

export function validateNutrition5kManifest(manifest, { requireOfficialSelection = true } = {}) {
  const errors = [];
  if (!isObject(manifest) || manifest.schemaVersion !== 1) errors.push("schemaVersion must be 1");
  if (manifest?.sourceRepositoryRevision !== SOURCE_REVISION) errors.push("source repository revision is not pinned");
  if (!Array.isArray(manifest?.cases)) errors.push("cases must be an array");

  const fixtures = Array.isArray(manifest?.cases) ? manifest.cases : [];
  if (requireOfficialSelection && fixtures.length !== 24) errors.push("exactly 24 fixtures are required");
  const opaqueIds = new Set();
  const dishIds = new Set();
  const quartiles = new Map();
  for (const fixture of fixtures) {
    if (!isObject(fixture)) {
      errors.push("fixture must be an object");
      continue;
    }
    if (!/^n5k-\d{2}$/.test(fixture.opaqueId ?? "") || opaqueIds.has(fixture.opaqueId)) {
      errors.push("opaque fixture IDs must be unique n5k ordinals");
    }
    opaqueIds.add(fixture.opaqueId);
    if (!/^dish_\d{10}$/.test(fixture.dishId ?? "") || dishIds.has(fixture.dishId)) {
      errors.push("dish IDs must be unique official IDs");
    }
    dishIds.add(fixture.dishId);
    if (fixture.split !== "rgb_test") errors.push("every fixture must be in rgb_test");
    if (!Number.isInteger(fixture.calorieQuartile) || fixture.calorieQuartile < 1 || fixture.calorieQuartile > 4) {
      errors.push("fixture has an invalid calorie quartile");
    } else {
      quartiles.set(fixture.calorieQuartile, (quartiles.get(fixture.calorieQuartile) ?? 0) + 1);
    }
    if (!isGroundTruth(fixture.groundTruth)) errors.push("fixture ground truth is invalid");
    if (!Number.isInteger(fixture.ingredientCount) || fixture.ingredientCount < 1) errors.push("ingredient count is invalid");
    if (typeof fixture.materiallyAmbiguous !== "boolean" || fixture.materiallyAmbiguous !== (fixture.ingredientCount > 1)) {
      errors.push("material ambiguity must match mixed-plate ingredient count");
    }
    if (!Array.isArray(fixture.expectedPrimaryCategoryAliases) || fixture.expectedPrimaryCategoryAliases.length === 0
      || !fixture.expectedPrimaryCategoryAliases.every((value) => typeof value === "string" && value.trim().length > 0)) {
      errors.push("primary category aliases are invalid");
    }
    if (!isApprovedFixtureSource(fixture.source, fixture.dishId)) errors.push("fixture source is not an approved immutable object");
  }
  if (requireOfficialSelection && ![1, 2, 3, 4].every((quartile) => quartiles.get(quartile) === 6)) {
    errors.push("each calorie quartile must contain six fixtures");
  }
  if (requireOfficialSelection && !sameJson(manifest?.metadataSources, EXPECTED_METADATA_SOURCES)) {
    errors.push("official metadata source pins are required");
  }
  if (requireOfficialSelection && typeof manifest?.selectionProcedure !== "string") {
    errors.push("selection procedure is required");
  }
  if (requireOfficialSelection && !hasRequiredAttribution(manifest?.attribution)) errors.push("attribution is required");
  return { ok: errors.length === 0, errors: [...new Set(errors)] };
}

export function validateSingaporeReview(review) {
  const errors = [];
  if (!isObject(review) || review.schemaVersion !== 1) errors.push("schemaVersion must be 1");
  if (typeof review?.scope !== "string" || review.scope.length === 0) errors.push("scope is required");
  if (!Array.isArray(review?.cases) || review.cases.length !== SINGAPORE_REVIEW_DISHES.length) {
    errors.push("exactly eight qualitative cases are required");
  }
  const cases = Array.isArray(review?.cases) ? review.cases : [];
  if (JSON.stringify(cases.map((entry) => entry?.dish)) !== JSON.stringify(SINGAPORE_REVIEW_DISHES)) {
    errors.push("qualitative dishes must use the approved ordered names");
  }
  for (const entry of cases) {
    if (!isObject(entry) || Object.keys(entry).sort().join(",") !== "ambiguityThemes,dish,qualitativeOnly") {
      errors.push("qualitative cases may not contain ground truth, images, scores, or promotion fields");
      continue;
    }
    if (entry.qualitativeOnly !== true) errors.push("qualitativeOnly must be true");
    if (!Array.isArray(entry.ambiguityThemes) || entry.ambiguityThemes.length < 1 || entry.ambiguityThemes.length > 4
      || !entry.ambiguityThemes.every((theme) => typeof theme === "string" && theme.trim().length > 0 && theme.length <= 100)) {
      errors.push("ambiguity themes must be nonempty and bounded");
    }
  }
  return { ok: errors.length === 0, errors: [...new Set(errors)] };
}

export async function fetchNutrition5kFixtures({
  manifest,
  destination = DEFAULT_DESTINATION,
  acceptLicense,
  transport = fetch,
  timeoutMs = REQUEST_TIMEOUT_MS,
  maxBytes = MAX_DOWNLOAD_BYTES,
  log = console.log,
  validateManifest = (value) => validateNutrition5kManifest(value),
  allowTemporaryDestination = false,
  signal,
  hashReadStream = createReadStream
}) {
  if (acceptLicense !== true) throw new Error("Fixture retrieval requires the literal --accept-license flag.");
  const validation = validateManifest(manifest);
  if (!validation?.ok) throw new Error("Nutrition5k manifest is invalid.");
  if (typeof transport !== "function") throw new TypeError("Fixture transport must be a function.");
  if (typeof hashReadStream !== "function") throw new TypeError("Fixture hash stream must be a function.");
  throwIfAborted(signal);

  const destinationPath = resolve(destination);
  assertIgnoredFixtureDestination(destinationPath, allowTemporaryDestination);
  throwIfAborted(signal);
  await mkdir(destinationPath, { recursive: true });
  let downloaded = 0;
  let verifiedExisting = 0;
  for (const fixture of manifest.cases) {
    throwIfAborted(signal);
    const output = join(destinationPath, `${fixture.opaqueId}.png`);
    if (await hasExpectedHash(output, fixture.source.pngSha256, signal, hashReadStream)) {
      throwIfAborted(signal);
      verifiedExisting += 1;
      continue;
    }
    await rm(output, { force: true });
    await downloadFixture({ fixture, output, transport, timeoutMs, maxBytes, signal });
    downloaded += 1;
  }
  log(`Verified ${downloaded + verifiedExisting} official Nutrition5k fixtures.`);
  return { downloaded, verifiedExisting };
}

async function downloadFixture({ fixture, output, transport, timeoutMs, maxBytes, signal }) {
  const temporary = `${output}.partial-${process.pid}-${Math.random().toString(16).slice(2)}`;
  const abortScope = createAbortScope(signal, timeoutMs);
  let response;
  let renamed = false;
  try {
    response = await requestApprovedObject(fixture, transport, abortScope.signal);
    throwIfAborted(abortScope.signal);
    if (response.status < 200 || response.status >= 300) {
      await cancelResponseBody(response.body);
      throw new Error(`Fixture download returned HTTP ${response.status}.`);
    }
    if (!response.body) throw new Error("Fixture download did not include a body.");
    const digest = createHash("sha256");
    let received = 0;
    const limit = new Transform({
      transform(chunk, encoding, callback) {
        received += chunk.length;
        if (received > maxBytes) {
          callback(new Error("Fixture download exceeds its byte limit."));
          return;
        }
        digest.update(chunk);
        callback(null, chunk);
      }
    });
    await pipeline(
      toNodeReadable(response.body),
      limit,
      createWriteStream(temporary, { flags: "wx", mode: 0o600 }),
      { signal: abortScope.signal }
    );
    throwIfAborted(abortScope.signal);
    const actual = digest.digest("hex");
    if (actual !== fixture.source.pngSha256) throw new Error("Fixture SHA-256 did not match the manifest.");
    throwIfAborted(abortScope.signal);
    await rename(temporary, output);
    renamed = true;
  } catch (error) {
    if (abortScope.signal.aborted) throw abortError();
    throw error;
  } finally {
    abortScope.dispose();
    if (!renamed) await rm(temporary, { force: true });
  }
}

async function requestApprovedObject(fixture, transport, signal) {
  let url = new URL(fixture.source.url);
  for (let redirect = 0; redirect <= MAX_REDIRECTS; redirect += 1) {
    throwIfAborted(signal);
    assertApprovedUrl(url, fixture);
    let response;
    try {
      response = await transport(url, { redirect: "manual", signal });
    } catch (error) {
      if (signal.aborted) throw abortError();
      throw error;
    }
    throwIfAborted(signal);
    if (!response || !Number.isInteger(response.status)) throw new Error("Fixture transport returned an invalid response.");
    if (response.status < 300 || response.status >= 400) return response;
    const location = readHeader(response.headers, "location");
    await cancelResponseBody(response.body);
    if (!location) throw new Error("Fixture redirect did not include a location.");
    url = new URL(location, url);
    assertApprovedUrl(url, fixture);
  }
  throw new Error("Fixture download exceeded the redirect limit.");
}

function createAbortScope(externalSignal, timeoutMs) {
  const controller = new AbortController();
  const abort = () => controller.abort();
  if (externalSignal?.aborted) abort();
  externalSignal?.addEventListener("abort", abort, { once: true });
  const timeout = setTimeout(abort, timeoutMs);
  return {
    signal: controller.signal,
    dispose() {
      clearTimeout(timeout);
      externalSignal?.removeEventListener("abort", abort);
    }
  };
}

async function cancelResponseBody(body) {
  if (!body) return;
  if (typeof body.cancel === "function") {
    await body.cancel();
    return;
  }
  if (typeof body.destroy === "function") {
    body.destroy();
    return;
  }
  if (typeof body.resume === "function") body.resume();
}

function throwIfAborted(signal) {
  if (signal?.aborted) throw abortError();
}

function abortError() {
  const error = new Error("Fixture retrieval aborted.");
  error.name = "AbortError";
  return error;
}

function assertApprovedUrl(url, fixture) {
  if (url.protocol !== "https:" || url.hostname !== OFFICIAL_HOST) {
    throw new Error("Fixture redirect targets an unapproved host.");
  }
  const expectedPath = `/download/storage/v1/b/nutrition5k_dataset/o/${encodeURIComponent(fixture.source.objectPath)}`;
  if (url.pathname !== expectedPath || url.searchParams.get("generation") !== fixture.source.generation
    || url.searchParams.get("alt") !== "media") {
    throw new Error("Fixture redirect targets an unapproved object.");
  }
}

function isApprovedFixtureSource(source, dishId) {
  if (!isObject(source) || typeof source.objectPath !== "string" || typeof source.generation !== "string"
    || !/^\d+$/.test(source.generation) || !/^[a-f0-9]{64}$/.test(source.pngSha256 ?? "")) return false;
  if (source.objectPath !== `nutrition5k_dataset/imagery/realsense_overhead/${dishId}/rgb.png`) return false;
  try {
    assertApprovedUrl(new URL(source.url), { source });
    return true;
  } catch {
    return false;
  }
}

function isGroundTruth(value) {
  return isObject(value) && ["calories", "proteinGrams", "carbohydrateGrams", "fatGrams"]
    .every((key) => Number.isFinite(value[key]) && value[key] >= 0);
}

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function sameJson(left, right) {
  return JSON.stringify(left) === JSON.stringify(right);
}

function hasRequiredAttribution(value) {
  return isObject(value)
    && typeof value.citation === "string"
    && value.paperUrl === "https://openaccess.thecvf.com/content/CVPR2021/html/Thames_Nutrition5k_Towards_Automatic_Nutritional_Understanding_of_Generic_Food_CVPR_2021_paper.html"
    && value.repositoryUrl === "https://github.com/google-research-datasets/Nutrition5k"
    && value.licenseUrl === "https://creativecommons.org/licenses/by/4.0/legalcode"
    && typeof value.limitation === "string";
}

function readHeader(headers, name) {
  if (typeof headers?.get === "function") return headers.get(name);
  if (!isObject(headers)) return undefined;
  const key = Object.keys(headers).find((candidate) => candidate.toLowerCase() === name);
  return key === undefined ? undefined : String(headers[key]);
}

function toNodeReadable(body) {
  return typeof body?.pipe === "function" ? body : Readable.fromWeb(body);
}

async function hasExpectedHash(path, expected, signal, hashReadStream) {
  throwIfAborted(signal);
  try {
    const metadata = await stat(path);
    if (!metadata.isFile()) return false;
  } catch {
    return false;
  }
  throwIfAborted(signal);
  const digest = createHash("sha256");
  for await (const chunk of hashReadStream(path, { signal })) {
    throwIfAborted(signal);
    digest.update(chunk);
    throwIfAborted(signal);
  }
  throwIfAborted(signal);
  return digest.digest("hex") === expected;
}

function assertIgnoredFixtureDestination(destination, allowTemporaryDestination) {
  const expected = resolve(DEFAULT_DESTINATION);
  if (destination !== expected && allowTemporaryDestination !== true) {
    throw new Error("Nutrition5k fixtures may only be written to the ignored fixture image directory.");
  }
}

async function main() {
  const acceptLicense = process.argv.slice(2).length === 1 && process.argv[2] === "--accept-license";
  if (!acceptLicense) throw new Error("Run with the literal --accept-license flag after reviewing CC BY 4.0.");
  const manifest = JSON.parse(await readFile(DEFAULT_MANIFEST_PATH, "utf8"));
  console.log("Nutrition5k data is CC BY 4.0: https://creativecommons.org/licenses/by/4.0/legalcode");
  console.log(`Retrieving only manifest-pinned RGB PNGs to ${DEFAULT_DESTINATION}`);
  await fetchNutrition5kFixtures({ manifest, acceptLicense, destination: DEFAULT_DESTINATION });
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main().catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
