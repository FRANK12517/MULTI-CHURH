import { cp, mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const expectedUrl = "https://hysbhtdjasgpcieutyeg.supabase.co";
const url = process.env.SUPABASE_URL;
const publishableKey = process.env.SUPABASE_PUBLISHABLE_KEY;
const output = resolve(root, process.env.BUILD_OUTPUT_DIR || "dist");

if (process.env.SUPABASE_SERVICE_ROLE_KEY) {
  throw new Error("Refusing to build browser assets while SUPABASE_SERVICE_ROLE_KEY is present.");
}
if (url !== expectedUrl) {
  throw new Error(`SUPABASE_URL must target the dedicated test project (${expectedUrl}).`);
}
if (!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey || "")) {
  throw new Error("SUPABASE_PUBLISHABLE_KEY must be the test project's publishable key.");
}

const source = await readFile(resolve(root, "index.html"), "utf8");
const repositoryModule = await readFile(resolve(root, "backend-repositories.js"), "utf8");
const repositoryEntry = await readFile(resolve(root, "backend-repositories-entry.js"), "utf8");
const accessModule = await readFile(resolve(root, "society-access.js"), "utf8");
const realMemberConsole = await readFile(resolve(root, "real-member-console.js"), "utf8");
const anchor = '  <script id="fk-supabase">';
if (source.split(anchor).length !== 2) {
  throw new Error("Expected one Supabase client configuration anchor in index.html.");
}
const configScript = `<script id="fk-public-config">window.FK_PUBLIC_CONFIG=Object.freeze(${JSON.stringify({
  SUPABASE_URL: url,
  SUPABASE_PUBLISHABLE_KEY: publishableKey,
})});</script>\n`;
const built = source.replace(anchor, `  ${configScript}${anchor.trimStart()}`);

await mkdir(output, { recursive: true });
const outputFile = resolve(output, "index.html");
try {
  await readFile(outputFile);
  throw new Error(`Refusing to overwrite existing build output: ${outputFile}`);
} catch (error) {
  if (error?.code !== "ENOENT") throw error;
}
await writeFile(outputFile, built, { flag: "wx" });
await writeFile(resolve(output, "backend-repositories.js"), repositoryModule, { flag: "wx" });
await writeFile(resolve(output, "backend-repositories-entry.js"), repositoryEntry, { flag: "wx" });
await writeFile(resolve(output, "society-access.js"), accessModule, { flag: "wx" });
await writeFile(resolve(output, "real-member-console.js"), realMemberConsole, { flag: "wx" });
await cp(resolve(root, "assets"), resolve(output, "assets"), {
  recursive: true,
  force: false,
  errorOnExist: true,
});
console.log(`Built test-project preview at ${outputFile}`);
