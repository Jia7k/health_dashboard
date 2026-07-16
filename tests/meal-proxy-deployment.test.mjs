import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { mkdtemp, readdir, readFile, rm, stat, writeFile } from "node:fs/promises";
import { once } from "node:events";
import { createServer } from "node:https";
import { tmpdir } from "node:os";
import { join } from "node:path";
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

function runProcess(command, args, { env, input, timeoutMs = 5_000 }) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { env, stdio: ["pipe", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    child.stdout.setEncoding("utf8");
    child.stderr.setEncoding("utf8");
    child.stdout.on("data", (chunk) => { stdout += chunk; });
    child.stderr.on("data", (chunk) => { stderr += chunk; });
    const timer = setTimeout(() => child.kill("SIGKILL"), timeoutMs);
    child.on("error", (error) => { clearTimeout(timer); reject(error); });
    child.on("close", (code, signal) => { clearTimeout(timer); resolve({ code, signal, stdout, stderr }); });
    child.stdin.end(input);
  });
}

test("deployment configuration exposes only the meal-estimate function with route-scoped security headers", async () => {
  const [vercelSource, packageSource, lockSource, handlers] = await Promise.all([
    source("meal-proxy/vercel.json"),
    source("meal-proxy/package.json"),
    source("meal-proxy/package-lock.json"),
    apiFiles()
  ]);
  const vercel = JSON.parse(vercelSource);
  const packageJson = JSON.parse(packageSource);
  const packageLock = JSON.parse(lockSource);

  assert.deepEqual(handlers, ["meal-estimate.mjs"]);
  assert.equal(vercel.$schema, "https://openapi.vercel.sh/vercel.json");
  assert.deepEqual(Object.keys(vercel).sort(), ["$schema", "functions", "headers"]);
  assert.deepEqual(vercel.functions, {
    "api/meal-estimate.mjs": {
      maxDuration: 60,
      supportsCancellation: true
    }
  });
  assert.equal(packageJson.engines.node, "24.x");
  assert.equal(packageLock.packages[""].engines.node, packageJson.engines.node);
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
  assert.match(
    proxyReadme,
    /OPENAI_MODEL.*exact evaluated catalog identifier.*gpt-5\.6-terra.*re-evaluat.*before.*change/is
  );
  assert.match(proxyReadme, /60-second.*10.*source IP.*429/is);
  assert.match(proxyReadme, /not medical advice or measurements/i);
  assert.match(proxyReadme, /not intentionally retain photos server-side/i);
  assert.match(proxyReadme, /up to 30 days/i);
  assert.match(rootReadme, /core iPhone and manual-meal experience.*local.*offline/is);
  assert.match(rootReadme, /endpoint.*token.*configured.*settings connection test.*bearer-authenticated JSON request.*Vercel.*no photo.*cannot invoke OpenAI/is);
  assert.match(rootReadme, /photo analysis.*OpenAI.*explicit current consent/is);
});

test("deployed smoke checker asserts public error envelopes without exposing the bearer token", async () => {
  const [checker, proxyReadme] = await Promise.all([
    source("meal-proxy/scripts/smoke-check.zsh"),
    source("meal-proxy/README.md")
  ]);

  assert.match(checker, /^#!\/usr\/bin\/env zsh$/m);
  assert.match(checker, /read -r -s endpoint/);
  assert.match(checker, /read -r -s bearer/);
  assert.match(checker, /command curl -q --config -/);
  assert.match(checker, /connect-timeout/);
  assert.match(checker, /max-time/);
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
  assert.match(checker, /cmp -s .*missing-bearer\.body.*wrong-bearer\.body/s);
  assert.match(proxyReadme, /zsh meal-proxy\/scripts\/smoke-check\.zsh/);
  assert.doesNotMatch(proxyReadme, /read -r "MEAL_PROXY_URL\?/);

  await execFileAsync("zsh", ["-n", new URL("meal-proxy/scripts/smoke-check.zsh", root).pathname]);
});

test("smoke checker validates public deployed responses against an ephemeral local HTTPS server", async (t) => {
  const certificateDirectory = await mkdtemp(join(tmpdir(), "meal-proxy-smoke-test-"));
  t.after(() => rm(certificateDirectory, { recursive: true, force: true }));
  const certificatePath = join(certificateDirectory, "certificate.pem");
  const keyPath = join(certificateDirectory, "key.pem");
  const curlHome = join(certificateDirectory, "curl-home");
  await execFileAsync("mkdir", ["-m", "700", curlHome]);
  const tracePath = join(curlHome, "hostile-trace.txt");
  await writeFile(join(curlHome, ".curlrc"), `header = "X-Hostile: injected"\ntrace = "${tracePath}"\n`);
  await execFileAsync("openssl", [
    "req", "-x509", "-newkey", "rsa:2048", "-nodes",
    "-keyout", keyPath,
    "-out", certificatePath,
    "-subj", "/CN=127.0.0.1",
    "-addext", "subjectAltName=IP:127.0.0.1",
    "-days", "1"
  ]);

  const fixtureToken = "fixture-bearer-token";
  const envelopes = {
    method: JSON.stringify({ schemaVersion: 1, error: { code: "METHOD_NOT_ALLOWED", message: "The request method is not allowed." } }),
    auth: JSON.stringify({ schemaVersion: 1, error: { code: "AUTH_REQUIRED", message: "Authentication is required." } }),
    contentType: JSON.stringify({ schemaVersion: 1, error: { code: "INVALID_CONTENT_TYPE", message: "The request content type is not supported." } })
  };
  const securityHeaders = {
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
    "referrer-policy": "no-referrer",
    "x-frame-options": "DENY",
    "content-type": "application/json; charset=utf-8"
  };
  const observed = [];
  const server = createServer({
    key: await readFile(keyPath),
    cert: await readFile(certificatePath)
  }, (request, response) => {
    const chunks = [];
    request.on("data", (chunk) => chunks.push(chunk));
    request.on("end", () => {
      observed.push({ path: request.url, method: request.method, authorization: request.headers.authorization ?? null, contentType: request.headers["content-type"] ?? null, hostile: request.headers["x-hostile"] ?? null, body: Buffer.concat(chunks).toString("utf8") });
      const authorized = request.headers.authorization === `Bearer ${fixtureToken}`;
      const [status, body] = request.method !== "POST"
        ? [405, envelopes.method]
        : !authorized
          ? [401, envelopes.auth]
          : [415, envelopes.contentType];
      response.writeHead(status, securityHeaders);
      response.end(body);
    });
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => server.close());
  const address = server.address();
  assert.equal(typeof address, "object");
  const endpoint = `https://127.0.0.1:${address.port}`;

  const result = await runProcess("zsh", [new URL("meal-proxy/scripts/smoke-check.zsh", root).pathname], {
    env: {
      PATH: process.env.PATH,
      HOME: curlHome,
      CURL_HOME: curlHome,
      TMPDIR: tmpdir(),
      CURL_CA_BUNDLE: certificatePath
    },
    input: `${endpoint}\n${fixtureToken}\n`
  });

  assert.equal(result.code, 0, result.stderr);
  assert.equal(result.signal, null);
  assert.deepEqual(observed, [
    { path: "/api/meal-estimate", method: "GET", authorization: null, contentType: null, hostile: null, body: "" },
    { path: "/api/meal-estimate", method: "POST", authorization: null, contentType: null, hostile: null, body: "" },
    { path: "/api/meal-estimate", method: "POST", authorization: "Bearer invalid-smoke-check-token", contentType: null, hostile: null, body: "" },
    { path: "/api/meal-estimate", method: "POST", authorization: `Bearer ${fixtureToken}`, contentType: "application/json", hostile: null, body: "{}" }
  ]);
  await assert.rejects(stat(tracePath));
  assert.equal(result.stdout, [
    "PASS unsupported-method",
    "PASS missing-bearer",
    "PASS wrong-bearer",
    "PASS json-with-valid-bearer",
    "PASS deployed-smoke-check",
    ""
  ].join("\n"));
  assert.match(result.stderr, /HTTPS meal-proxy base URL:/);
  assert.match(result.stderr, /Personal bearer token:/);
  for (const unsafeValue of [fixtureToken, endpoint, ...Object.values(envelopes)]) {
    assert.doesNotMatch(`${result.stdout}\n${result.stderr}`, new RegExp(unsafeValue.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")));
  }
});

test("smoke checker fails closed for malformed public envelopes and missing security headers", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "meal-proxy-smoke-negative-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const certificatePath = join(directory, "certificate.pem");
  const keyPath = join(directory, "key.pem");
  await execFileAsync("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", keyPath, "-out", certificatePath, "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1", "-days", "1"]);
  const key = await readFile(keyPath);
  const cert = await readFile(certificatePath);
  const safeHeaders = {
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
    "referrer-policy": "no-referrer",
    "x-frame-options": "DENY"
  };
  const expected = JSON.stringify({ schemaVersion: 1, error: { code: "METHOD_NOT_ALLOWED", message: "The request method is not allowed." } });

  for (const scenario of [
    { name: "malformed-envelope", headers: safeHeaders, body: `${expected}\n` },
    { name: "missing-security-header", headers: { ...safeHeaders, "x-frame-options": undefined }, body: expected }
  ]) {
    const server = createServer({ key, cert }, (_request, response) => {
      const headers = Object.fromEntries(Object.entries(scenario.headers).filter(([, value]) => value !== undefined));
      response.writeHead(405, headers);
      response.end(scenario.body);
    });
    server.listen(0, "127.0.0.1");
    await once(server, "listening");
    const address = server.address();
    assert.equal(typeof address, "object");
    const fixtureToken = "fixture-negative-token";
    const result = await runProcess("zsh", [new URL("meal-proxy/scripts/smoke-check.zsh", root).pathname], {
      env: { PATH: process.env.PATH, HOME: directory, TMPDIR: tmpdir(), CURL_CA_BUNDLE: certificatePath },
      input: `https://127.0.0.1:${address.port}\n${fixtureToken}\n`
    });
    await new Promise((resolve) => server.close(resolve));
    assert.equal(result.code, 1, scenario.name);
    assert.match(result.stderr, /^HTTPS meal-proxy base URL: \nPersonal bearer token: \nFAIL unsupported-method\n$/);
    assert.doesNotMatch(`${result.stdout}\n${result.stderr}`, new RegExp(`${fixtureToken}|${expected.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}`));
  }
});

test("tracked source contains no configured secret or production meal endpoint", async () => {
  const { stdout } = await execFileAsync("git", ["ls-files"], { cwd: new URL("../", import.meta.url) });
  const trackedFiles = stdout.trim().split("\n").filter(Boolean);
  const openAiKeyName = `OPENAI_API_${"KEY"}`;
  const accessTokenName = `APP_ACCESS_${"TOKEN"}`;
  const forbiddenSecret = new RegExp(`(?:${openAiKeyName}|${accessTokenName})=\\S+|s${"k"}-[A-Za-z0-9_-]{20,}`);

  for (const file of trackedFiles) {
    if (file.startsWith("docs/superpowers/plans/")) continue;
    const content = await readFile(new URL(file, root), "utf8");
    assert.doesNotMatch(content, forbiddenSecret, `${file} contains a configured secret`);
    const mealEndpoints = content.match(/https:\/\/[^\s)]+\/api\/meal-estimate/gi) ?? [];
    for (const endpoint of mealEndpoints) {
      assert.match(endpoint, /^https:\/\/(?:127\.0\.0\.1|localhost|[a-z0-9.-]+\.test)(?::\d+)?\/api\/meal-estimate$/i, `${file} contains a production meal endpoint`);
    }
  }
});
