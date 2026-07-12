import { mkdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import { createHash, randomUUID } from "node:crypto";
import { dirname } from "node:path";

const transactionJournalName = ".json-transaction-journal.json";

export async function readJson(filePath, fallback) {
  let raw;
  try {
    raw = await readFile(filePath, "utf8");
  } catch (error) {
    if (error.code === "ENOENT") return fallback;
    throw error;
  }

  return raw.trim() ? JSON.parse(raw) : fallback;
}

export async function writeJsonAtomic(filePath, value) {
  const directory = dirname(filePath);
  const temporaryPath = `${filePath}.${randomUUID()}.tmp`;

  await mkdir(directory, { recursive: true });
  await writeFile(temporaryPath, `${JSON.stringify(value, null, 2)}\n`, "utf8");
  await rename(temporaryPath, filePath);
}

export async function writeJsonTransaction(dataDir, updates, options = {}) {
  const allowedFileNames = normalizeAllowlist(options.allowedFileNames);
  const normalizedUpdates = normalizeUpdates(updates, allowedFileNames);
  await recoverJsonTransaction(dataDir, { allowedFileNames });

  const targets = [];
  for (const { fileName } of normalizedUpdates) {
    const path = `${dataDir}/${fileName}`;
    try {
      const raw = await readFile(path);
      targets.push({ fileName, existed: true, rawBytes: raw });
    } catch (error) {
      if (error.code !== "ENOENT") throw error;
      targets.push({ fileName, existed: false, rawBytes: null });
    }
  }

  const journalPath = `${dataDir}/${transactionJournalName}`;
  await writeJsonAtomic(journalPath, {
    version: 2,
    targets: targets.map(serializeSnapshot)
  });
  try {
    for (let index = 0; index < normalizedUpdates.length; index += 1) {
      const update = normalizedUpdates[index];
      await writeJsonAtomic(`${dataDir}/${update.fileName}`, update.value);
      await options.afterTargetWrite?.({ index, fileName: update.fileName });
    }
    await rm(journalPath, { force: true });
  } catch (error) {
    try {
      await options.beforeRollback?.();
      await restoreTargets(dataDir, targets);
      await rm(journalPath, { force: true });
    } catch {
      // A retained journal makes the interrupted rollback recoverable by the next locked request.
    }
    throw error;
  }
}

export async function recoverJsonTransaction(dataDir, options = {}) {
  const allowedFileNames = normalizeAllowlist(options.allowedFileNames);
  const journalPath = `${dataDir}/${transactionJournalName}`;
  let raw;
  try {
    raw = await readFile(journalPath, "utf8");
  } catch (error) {
    if (error.code === "ENOENT") return false;
    throw error;
  }
  if (!raw.trim()) throw new Error("Invalid JSON transaction journal.");
  let journal;
  try {
    journal = JSON.parse(raw);
  } catch {
    throw new Error("Invalid JSON transaction journal.");
  }
  if (!journal || journal.version !== 2 || !Array.isArray(journal.targets) || journal.targets.length === 0) {
    throw new Error("Invalid JSON transaction journal.");
  }
  const names = new Set();
  const targets = journal.targets.map((snapshot) => normalizeSnapshot(snapshot, allowedFileNames, names));
  await restoreTargets(dataDir, targets);
  await rm(journalPath, { force: true });
  return true;
}

async function restoreTargets(dataDir, targets) {
  for (const target of targets) {
    const path = `${dataDir}/${target.fileName}`;
    if (target.existed) await writeRawAtomic(path, target.rawBytes);
    else await rm(path, { force: true });
  }
}

async function writeRawAtomic(filePath, value) {
  const directory = dirname(filePath);
  const temporaryPath = `${filePath}.${randomUUID()}.tmp`;
  await mkdir(directory, { recursive: true });
  await writeFile(temporaryPath, value);
  await rename(temporaryPath, filePath);
}

function normalizeUpdates(updates, allowedFileNames) {
  if (!Array.isArray(updates) || updates.length === 0) {
    throw new TypeError("JSON transaction requires at least one update.");
  }
  const names = new Set();
  return updates.map((update) => {
    if (!update || !isSafeFileName(update.fileName) || !Object.hasOwn(update, "value")) {
      throw new TypeError("Each JSON transaction update needs a safe fileName and value.");
    }
    if (!allowedFileNames.has(update.fileName)) {
      throw new TypeError("JSON transaction target is outside the allowlist.");
    }
    if (names.has(update.fileName)) throw new TypeError("JSON transaction target names must be unique.");
    names.add(update.fileName);
    return { fileName: update.fileName, value: update.value };
  });
}

function normalizeSnapshot(snapshot, allowedFileNames, names) {
  if (!snapshot || !isSafeFileName(snapshot.fileName) || typeof snapshot.existed !== "boolean") {
    throw new Error("Invalid JSON transaction snapshot.");
  }
  if (!allowedFileNames.has(snapshot.fileName)) {
    throw new Error("JSON transaction journal target is outside the allowlist.");
  }
  if (names.has(snapshot.fileName)) throw new Error("JSON transaction journal has duplicate targets.");
  names.add(snapshot.fileName);
  if (!snapshot.existed) {
    if (snapshot.rawBase64 !== null || snapshot.checksum !== null) {
      throw new Error("Invalid JSON transaction snapshot.");
    }
    return { fileName: snapshot.fileName, existed: false, rawBytes: null };
  }
  const rawBytes = decodeCanonicalBase64(snapshot.rawBase64);
  if (typeof snapshot.checksum !== "string" || !/^[a-f0-9]{64}$/.test(snapshot.checksum)) {
    throw new Error("Invalid JSON transaction snapshot checksum.");
  }
  const checksum = sha256(rawBytes);
  if (checksum !== snapshot.checksum) throw new Error("JSON transaction snapshot checksum mismatch.");
  return {
    fileName: snapshot.fileName,
    existed: true,
    rawBytes
  };
}

function serializeSnapshot(snapshot) {
  if (!snapshot.existed) {
    return { fileName: snapshot.fileName, existed: false, rawBase64: null, checksum: null };
  }
  return {
    fileName: snapshot.fileName,
    existed: true,
    rawBase64: snapshot.rawBytes.toString("base64"),
    checksum: sha256(snapshot.rawBytes)
  };
}

function decodeCanonicalBase64(value) {
  const pattern = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;
  if (typeof value !== "string" || !pattern.test(value)) {
    throw new Error("Invalid canonical base64 in JSON transaction journal.");
  }
  const bytes = Buffer.from(value, "base64");
  if (bytes.toString("base64") !== value) {
    throw new Error("Invalid canonical base64 in JSON transaction journal.");
  }
  return bytes;
}

function sha256(value) {
  return createHash("sha256").update(value).digest("hex");
}

function normalizeAllowlist(value) {
  if (!value || typeof value[Symbol.iterator] !== "function") {
    throw new TypeError("JSON transaction requires an explicit file allowlist.");
  }
  const names = new Set(value);
  if (names.size === 0 || [...names].some((name) => !isSafeFileName(name))) {
    throw new TypeError("JSON transaction file allowlist is invalid.");
  }
  return names;
}

function isSafeFileName(value) {
  return typeof value === "string"
    && value.length > 0
    && value !== transactionJournalName
    && !value.includes("/")
    && !value.includes("\\")
    && value !== "."
    && value !== "..";
}
