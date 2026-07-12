import { networkInterfaces } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { createAppServer } from "./lib/app-server.mjs";

const root = fileURLToPath(new URL(".", import.meta.url));
const publicDir = join(root, "public");
const dataDir = join(root, "data");
const port = Number(process.env.PORT || 3000);
const host = process.env.HOST || "127.0.0.1";
const server = createAppServer({ publicDir, dataDir });

server.listen(port, host, () => {
  const localUrl = `http://127.0.0.1:${port}`;
  console.log(`Habit Health Tracker is running at ${localUrl}`);
  if (host === "0.0.0.0") {
    const urls = localNetworkUrls(port);
    if (urls.length) {
      console.log("Health sync helpers can post to:");
      urls.forEach((url) => console.log(`  ${url}/api/health/import`));
    } else {
      console.log(`Health sync helpers can post to http://YOUR_MAC_IP:${port}/api/health/import`);
    }
  }
});

function localNetworkUrls(serverPort) {
  return Object.values(networkInterfaces())
    .flat()
    .filter((item) => item && item.family === "IPv4" && !item.internal)
    .map((item) => `http://${item.address}:${serverPort}`);
}
