import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const root = fileURLToPath(new URL("..", import.meta.url));
const build = join(root, "scripts", "build-preview.mjs");
const expectedUrl = "https://hysbhtdjasgpcieutyeg.supabase.co";

function runBuild(output, extra = {}) {
  return spawnSync(process.execPath, [build], {
    cwd: root,
    encoding: "utf8",
    env: {
      ...process.env,
      SUPABASE_URL: expectedUrl,
      SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test-placeholder",
      SUPABASE_SERVICE_ROLE_KEY: "",
      BUILD_OUTPUT_DIR: output,
      ...extra,
    },
  });
}

test("build injects only the dedicated test URL and publishable key", async () => {
  const temp = await mkdtemp(join(tmpdir(), "mc-finance-build-"));
  try {
    const result = runBuild(temp);
    assert.equal(result.status, 0, result.stderr);
    const html = await readFile(join(temp, "index.html"), "utf8");
    assert.match(html, /https:\/\/hysbhtdjasgpcieutyeg\.supabase\.co/);
    assert.match(html, /sb_publishable_test-placeholder/);
    assert.doesNotMatch(html, /SUPABASE_SERVICE_ROLE_KEY|service_role/);
  } finally {
    await rm(temp, { recursive: true, force: true });
  }
});

test("build rejects another Supabase project", async () => {
  const temp = await mkdtemp(join(tmpdir(), "mc-finance-build-"));
  try {
    const result = runBuild(temp, { SUPABASE_URL: "https://other.supabase.co" });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /dedicated test project/);
  } finally {
    await rm(temp, { recursive: true, force: true });
  }
});

test("build refuses a service-role secret", async () => {
  const temp = await mkdtemp(join(tmpdir(), "mc-finance-build-"));
  try {
    const result = runBuild(temp, { SUPABASE_SERVICE_ROLE_KEY: "never-inject" });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /SUPABASE_SERVICE_ROLE_KEY/);
  } finally {
    await rm(temp, { recursive: true, force: true });
  }
});
