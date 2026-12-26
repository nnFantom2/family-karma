import { readFileSync } from "node:fs";
import { strict as assert } from "node:assert";

const html = readFileSync(new URL("../index.html", import.meta.url), "utf8");
assert.ok(html.length > 10000, "index.html looks unexpectedly small");

const ids = [...html.matchAll(/\bid=["']([^"']+)["']/g)].map((match) => match[1]);
const duplicates = [...new Set(ids.filter((id, index) => ids.indexOf(id) !== index))];
assert.deepEqual(duplicates, [], `Duplicate HTML IDs: ${duplicates.join(", ")}`);

const requiredIds = [
  "createBackupBtn",
  "backupDownloadLink",
  "backupStatus",
  "familyHealthCheckBtn",
  "familyHealthResult",
  "teamTaskHistory",
  "closeMonthBtn",
  "auditEntries",
  "liveTasks",
  "pushStatus",
  "giftAddBtn",
  "giftAdminQueue",
];
const missingIds = requiredIds.filter((id) => !ids.includes(id));
assert.deepEqual(missingIds, [], `Missing critical UI IDs: ${missingIds.join(", ")}`);

const inlineScripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
  .filter((match) => !/\bsrc\s*=/i.test(match[1]))
  .map((match) => match[2])
  .filter((source) => source.trim().length > 0);
assert.ok(inlineScripts.length >= 2, "Expected both inline application scripts");

for (const [index, source] of inlineScripts.entries()) {
  try {
    new Function(source);
  } catch (error) {
    throw new Error(`Inline script ${index + 1} has a syntax error: ${error.message}`);
  }
}

assert.ok(html.includes("async function fetchAllRows"), "Paged data loading helper is missing");
assert.ok(html.includes("async function createFamilyBackup"), "Family backup export is missing");
assert.ok(html.includes("async function runFamilyHealthCheck"), "Read-only health diagnostics are missing");
assert.ok(html.includes("functions.invoke('family-backup'"), "Protected family backup endpoint is not wired to the frontend");
assert.ok(html.includes("function setupFamilyRealtime"), "Live family synchronization is missing");
assert.ok(!/SUPABASE_SERVICE_ROLE_KEY|VAPID_PRIVATE_KEY|service_role/i.test(html), "A server-side secret marker was found in the public frontend");

console.log(`FAMILY KARMA validation passed: ${inlineScripts.length} inline scripts, ${ids.length} unique IDs, required features present, no server-secret markers.`);
