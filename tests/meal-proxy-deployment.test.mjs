import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { readdir, readFile } from "node:fs/promises";
import { promisify } from "node:util";
import test from "node:test";

const execFileAsync = promisify(execFile);
const root = new URL("../", import.meta.url);

async function source(path) {
  return readFile(new URL(path, root), "utf8");
}

async function apiFiles(directory = new URL("../meal-proxy/api/", import.meta.url), prefix = "") {
  const entries = await readdir(directory, { withFileTypes: true });
  const files = await Promise.all(entries.map(async (entry) => {
    const relative = `${prefix}${entry.name}`;
    if (entry.isDirectory()) return apiFiles(new URL(`${entry.name}/`, directory), `${relative}/`);
    return entry.isFile() ? [relative] : [];
  }));
  return files.flat().sort();
}

test("deployment configuration exposes only the meal-estimate function with route-scoped security headers", async () => {
  const [vercelSource, packageSource, handlers] = await Promise.all([
    source("meal-proxy/vercel.json"),
    source("meal-proxy/package.json"),
    apiFiles()
  ]);
  const vercel = JSON.parse(vercelSource);
  const packageJson = JSON.parse(packageSource);

  assert.deepEqual(handlers, ["meal-estimate.mjs"]);
  assert.equal(vercel.$schema, "https://openapi.vercel.sh/vercel.json");
  assert.deepEqual(Object.keys(vercel).sort(), ["$schema", "headers"]);
  assert.equal(packageJson.engines.node, "24.x");
  assert.equal(vercel.headers.length, 1);
  assert.equal(vercel.headers[0].source, "/api/meal-estimate");
  assert.deepEqual(vercel.headers[0].headers, [
    { key: "Cache-Control", value: "no-store" },
    { key: "X-Content-Type-Options", value: "nosniff" },
    { key: "Referrer-Policy", value: "no-referrer" },
    { key: "X-Frame-Options", value: "DENY" }
  ]);
});

test("environment example is the only environment exception and ignored deployment artifacts stay private", async () => {
  const [ignore, example] = await Promise.all([
    source(".gitignore"),
    source("meal-proxy/.env.example")
  ]);

  assert.deepEqual(example.split(/\r?\n/).filter(Boolean), [
    `OPENAI_API_${"KEY"}=`,
    `APP_ACCESS_${"TOKEN"}=`,
    "OPENAI_MODEL="
  ]);
  const ignoreLines = new Set(ignore.split(/\r?\n/));
  for (const entry of [
    ".env*",
    "!.env.example",
    ".vercel/",
    "*.token",
    "*.token.json",
    "tests/fixtures/meal-evaluation/images/",
    "artifacts/meal-evaluation/"
  ]) {
    assert.ok(ignoreLines.has(entry), `missing ignored path: ${entry}`);
  }
  assert.doesNotMatch(ignore, /^!\.env\..*\.example$/m);
});

test("deployment documentation separates source evidence from paid, account, deployment, and physical gates", async () => {
  const [rootReadme, iosReadme, proxyReadme] = await Promise.all([
    source("README.md"),
    source("ios-health-sync/README.md"),
    source("meal-proxy/README.md")
  ]);
  const documentation = `${rootReadme}\n${iosReadme}\n${proxyReadme}`;

  for (const heading of [
    "## Source and local verification",
    "## Paid model gate",
    "## Account and deployment gate",
    "## Physical-device gate"
  ]) {
    assert.match(documentation, new RegExp(heading.replace(/[.*+?^${}()|[\\]\\]/g, "\\$&")));
  }
  for (const url of [
    "https://developers.openai.com/api/docs/guides/your-data",
    "https://help.openai.com/en/articles/9186755-managing-projects-in-the-api-platform",
    "https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety",
    "https://vercel.com/docs/project-configuration/vercel-json",
    "https://vercel.com/docs/functions/runtimes/node-js/node-js-versions",
    "https://vercel.com/docs/environment-variables",
    "https://vercel.com/docs/vercel-firewall/vercel-waf/rate-limiting"
  ]) {
    assert.ok(documentation.includes(url), `missing official source: ${url}`);
  }
  assert.match(proxyReadme, /OPENAI_MODEL.*immutable|immutable.*OPENAI_MODEL/is);
  assert.match(proxyReadme, /60-second.*10.*source IP.*429/is);
  assert.match(proxyReadme, /not medical advice or measurements/i);
  assert.match(proxyReadme, /not intentionally retain photos server-side/i);
  assert.match(proxyReadme, /up to 30 days/i);
});

test("deployed smoke checker asserts public error envelopes without exposing the bearer token", async () => {
  const [checker, proxyReadme] = await Promise.all([
    source("meal-proxy/scripts/smoke-check.zsh"),
    source("meal-proxy/README.md")
  ]);

  assert.match(checker, /^#!\/usr\/bin\/env zsh$/m);
  assert.match(checker, /read -r -s endpoint/);
  assert.match(checker, /read -r -s bearer/);
  assert.match(checker, /curl --config -/);
  assert.match(checker, /umask 077/);
  assert.match(checker, /mktemp -d/);
  assert.match(checker, /trap cleanup EXIT/);
  assert.match(checker, /unset endpoint bearer/);
  assert.match(checker, /METHOD_NOT_ALLOWED/);
  assert.match(checker, /AUTH_REQUIRED/);
  assert.match(checker, /INVALID_CONTENT_TYPE/);
  for (const header of [
    "Cache-Control: no-store",
    "X-Content-Type-Options: nosniff",
    "Referrer-Policy: no-referrer",
    "X-Frame-Options: DENY"
  ]) {
    assert.ok(checker.includes(header), `checker must assert ${header}`);
  }
  assert.match(checker, /missing_body.*wrong_body|wrong_body.*missing_body/s);
  assert.match(proxyReadme, /zsh meal-proxy\/scripts\/smoke-check\.zsh/);
  assert.doesNotMatch(proxyReadme, /read -r "MEAL_PROXY_URL\?/);

  await execFileAsync("zsh", ["-n", new URL("meal-proxy/scripts/smoke-check.zsh", root).pathname]);
});

test("tracked source contains no configured secret or production meal endpoint", async () => {
  const { stdout } = await execFileAsync("git", ["ls-files"], { cwd: new URL("../", import.meta.url) });
  const trackedFiles = stdout.trim().split("\n").filter(Boolean);
  const openAiKeyName = `OPENAI_API_${"KEY"}`;
  const accessTokenName = `APP_ACCESS_${"TOKEN"}`;
  const forbiddenSecret = new RegExp(`(?:${openAiKeyName}|${accessTokenName})=\\S+|s${"k"}-[A-Za-z0-9_-]{20,}`);
  const productionMealEndpoint = /https:\/\/[^\s)]+\.vercel\.app\/api\/meal-estimate/i;

  for (const file of trackedFiles) {
    if (file === "tests/meal-proxy-deployment.test.mjs" || file.startsWith("docs/superpowers/plans/")) continue;
    const content = await readFile(new URL(file, root), "utf8").catch(() => null);
    if (content === null) continue;
    assert.doesNotMatch(content, forbiddenSecret, `${file} contains a configured secret`);
    assert.doesNotMatch(content, productionMealEndpoint, `${file} contains a production meal endpoint`);
  }
});
