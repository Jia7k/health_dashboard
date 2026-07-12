import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { createAppServer } from "../lib/app-server.mjs";
import { writeJsonAtomic } from "../lib/storage.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));
const publicDir = join(root, "public");

export async function startTestServer({
  seedHealthRecords,
  seedHabits,
  seedEntries,
  seedProfile,
  transactionHooks,
  allowedHosts,
  requestBodyTimeoutMs,
  now,
  timeZone
} = {}) {
  const dataDir = await mkdtemp(join(tmpdir(), "habit-health-tracker-"));

  const seeds = [
    ["health-imports.json", seedHealthRecords],
    ["habits.json", seedHabits],
    ["habit-entries.json", seedEntries],
    ["profile.json", seedProfile]
  ];
  await Promise.all(seeds
    .filter(([, value]) => value !== undefined)
    .map(([fileName, value]) => writeJsonAtomic(join(dataDir, fileName), value)));

  const server = createAppServer({
    publicDir,
    dataDir,
    now,
    timeZone,
    transactionHooks,
    allowedHosts,
    requestBodyTimeoutMs
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  const { port } = server.address();

  return {
    baseUrl: `http://127.0.0.1:${port}`,
    dataDir,
    async close() {
      await new Promise((resolve, reject) => server.close((error) => (error ? reject(error) : resolve())));
      await rm(dataDir, { recursive: true, force: true });
    }
  };
}
