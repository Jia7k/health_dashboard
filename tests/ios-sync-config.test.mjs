import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const root = new URL("../", import.meta.url);

async function source(path) {
  return readFile(new URL(path, root), "utf8");
}

test("iPhone sync defaults to 120 days and is bounded at 180", async () => {
  const [contentView, healthKitClient, readme, iosReadme] = await Promise.all([
    source("ios-health-sync/ContentView.swift"),
    source("ios-health-sync/HealthKitClient.swift"),
    source("README.md"),
    source("ios-health-sync/README.md")
  ]);

  assert.match(contentView, /@State private var daysToSync = 120\.0/);
  assert.match(contentView, /in: 1\.\.\.180, step: 1/);
  assert.match(healthKitClient, /let days = max\(1, min\(count, 180\)\)/);

  const userGuides = `${readme}\n${iosReadme}`;
  assert.match(userGuides, /120 days/i);
  assert.match(userGuides, /1 to 180 days/i);
  assert.doesNotMatch(userGuides, /45-day|45 days|starts at \*\*30 days\*\*|1 to 90 days/i);
});
