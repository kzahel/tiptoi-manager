#!/usr/bin/env node
import { createHash, createPrivateKey, sign } from "node:crypto";
import { execFile, execFileSync } from "node:child_process";
import { chmod, mkdtemp, readFile, readdir, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

const ROOT = resolve(dirname(decodeURIComponent(new URL(import.meta.url).pathname)), "..");
const STORE = join(ROOT, "store/ios");
const cancellation = new AbortController();
for (const signal of ["SIGINT", "SIGTERM"]) {
  process.once(signal, () => cancellation.abort());
}
const requestSignal = milliseconds => AbortSignal.any([cancellation.signal, AbortSignal.timeout(milliseconds)]);
const pause = milliseconds => delay(milliseconds, undefined, { signal: cancellation.signal });
const BUNDLE_ID = "com.graehlarts.penlibrary";
const APP_NAME = "Pen Library for tiptoi";
const ASC = "https://api.appstoreconnect.apple.com";
const LOCALES = ["en-US", "de-DE", "fr-FR", "it", "nl-NL", "ru"];
const DISPLAYS = { "iphone-6.9": "APP_IPHONE_67", "ipad-13": "APP_IPAD_PRO_3GEN_129" };
const EDITABLE = new Set(["PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED",
  "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"]);
const LIVE = new Set(["READY_FOR_DISTRIBUTION", "READY_FOR_SALE"]);
const CONTACT_FIELDS = {
  contactFirstName: "IOS_REVIEW_CONTACT_FIRST_NAME",
  contactLastName: "IOS_REVIEW_CONTACT_LAST_NAME",
  contactEmail: "IOS_REVIEW_CONTACT_EMAIL",
  contactPhone: "IOS_REVIEW_CONTACT_PHONE",
};
const VERSION_ATTRIBUTES = { releaseType: "AFTER_APPROVAL", copyright: "2026 Kyle Graehl" };
const USAGE = `Usage: node scripts/ios_app_store.mjs <command>
  register-bundle-id
  status
  upload <archivePath>
  sync [--locales en-US,de-DE,...]
  release <version> <build> [--submit]`;

function required(name, pattern) {
  const value = process.env[name]?.trim();
  if (!value || (pattern && !pattern.test(value))) {
    throw new Error(`Missing or invalid ${name}`);
  }
  return value;
}

async function credentials() {
  const id = required("ASC_API_KEY_ID", /^[A-Z0-9]+$/);
  const issuer = required("ASC_API_ISSUER_ID", /^[a-f\d-]{36}$/i);
  const keyPath = process.env.ASC_API_KEY_PATH;
  const keyBase64 = process.env.ASC_API_KEY_P8_BASE64;
  if (Boolean(keyPath) === Boolean(keyBase64)) {
    throw new Error("Set exactly one of ASC_API_KEY_PATH and ASC_API_KEY_P8_BASE64");
  }
  try {
    const pem = keyPath ? await readFile(keyPath) : Buffer.from(keyBase64, "base64");
    const key = createPrivateKey(pem);
    if (key.asymmetricKeyDetails?.namedCurve !== "prime256v1") {
      throw new Error("Invalid signing curve");
    }
    return { id, issuer, key, pem };
  } catch {
    throw new Error("Could not read the App Store Connect ES256 private key");
  }
}

function jwt({ id, issuer, key }) {
  const encode = object => Buffer.from(JSON.stringify(object)).toString("base64url");
  const issued = Math.floor(Date.now() / 1000);
  const message = [
    encode({ alg: "ES256", kid: id, typ: "JWT" }),
    encode({ iss: issuer, iat: issued, exp: issued + 900, aud: "appstoreconnect-v1" }),
  ].join(".");
  const signature = sign("sha256", Buffer.from(message), { key, dsaEncoding: "ieee-p1363" });
  return `${message}.${signature.toString("base64url")}`;
}

class AscError extends Error {
  constructor(method, path, status, errors) {
    const details = errors.map(({ code, title, source }) => [code, title, source?.pointer].filter(Boolean).join(" ")).join("; ");
    super(`${method} ${path} failed (HTTP ${status})${details ? `: ${details}` : ""}`);
    this.status = status;
  }
}

class AppStoreConnect {
  constructor(auth) {
    this.auth = auth;
  }

  async request(path, { method = "GET", query = {}, body } = {}) {
    const url = new URL(path, ASC);
    if (url.origin !== ASC) throw new Error("Rejected an untrusted App Store Connect endpoint");
    for (const [name, value] of Object.entries(query)) url.searchParams.set(name, value);

    // Retry reads only. A lost response to a write requires a fresh read on the next run.
    for (let attempt = 0; ; attempt++) {
      let response;
      try {
        response = await fetch(url, {
          method, redirect: "error", signal: requestSignal(45_000),
          headers: {
            Authorization: `Bearer ${jwt(this.auth)}`,
            ...(body === undefined ? {} : { "Content-Type": "application/json" }),
          },
          body: body === undefined ? undefined : JSON.stringify(body),
        });
      } catch {
        cancellation.signal.throwIfAborted();
        if (method !== "GET" || attempt >= 3) {
          throw new Error(`${method} ${url.pathname} did not return a response. Check status before retrying.`);
        }
        await pause(1000 * 2 ** attempt);
        continue;
      }
      if (method === "GET" && attempt < 3 && (response.status === 429 || response.status >= 500)) {
        await response.body?.cancel();
        await pause(Math.min(30, Number(response.headers.get("retry-after")) || 2 ** attempt) * 1000);
        continue;
      }
      if (response.status === 204) return {};
      const json = await response.json().catch(() => ({}));
      if (!response.ok) throw new AscError(method, url.pathname, response.status, json.errors ?? []);
      if (!("data" in json)) throw new Error(`Missing data in ${method} ${url.pathname} response`);
      return json;
    }
  }

  async list(path, query = {}) {
    const rows = [];
    let result = await this.request(path, { query });
    for (;;) {
      rows.push(...result.data);
      if (!result.links?.next) return rows;
      result = await this.request(result.links.next);
    }
  }

  async get(path) {
    return (await this.request(path)).data;
  }

  async optional(path) {
    try {
      return await this.get(path);
    } catch (error) {
      if (error instanceof AscError && error.status === 404) return null;
      throw error;
    }
  }

  async create(path, type, attributes, relationships, included) {
    return (await this.request(path, {
      method: "POST", body: { data: { type, attributes, relationships }, included },
    })).data;
  }

  async update(path, resource, attributes, relationships) {
    return (await this.request(path, {
      method: "PATCH", body: { data: { ...ref(resource), attributes, relationships } },
    })).data;
  }
}

const ref = ({ type, id }) => ({ type, id });
const link = resource => ({ data: ref(resource) });
const state = resource => resource.attributes.appVersionState ?? resource.attributes.state ?? resource.attributes.appStoreState;
const appPath = app => `/v1/apps/${app.id}`;
const versionPath = version => `/v1/appStoreVersions/${version.id}`;

async function checkedApp(api) {
  const app = await api.get(`/v1/apps/${required("IOS_ASC_APP_ID", /^\d+$/)}`);
  if (app.attributes.bundleId !== BUNDLE_ID) throw new Error(`IOS_ASC_APP_ID must belong to ${BUNDLE_ID}`);
  return app;
}

function versionsFor(api, app) {
  return api.list(`${appPath(app)}/appStoreVersions`, { "filter[platform]": "IOS", limit: 100 });
}

function openSubmissions(api, app) {
  return api.list("/v1/reviewSubmissions", {
    "filter[app]": app.id, "filter[platform]": "IOS",
    "filter[state]": "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES,CANCELING,COMPLETING",
    include: "appStoreVersionForReview", limit: 100,
  });
}

function buildsFor(api, app, version, build) {
  const query = { "filter[app]": app.id, "filter[preReleaseVersion.platform]": "IOS", limit: 100, sort: "-uploadedDate" };
  if (version) query["filter[preReleaseVersion.version]"] = version;
  if (build) query["filter[version]"] = build;
  return api.list("/v1/builds", query);
}

async function waitForBuild(api, app, version, build) {
  const deadline = Date.now() + 30 * 60_000;
  while (Date.now() < deadline) {
    const [row] = await buildsFor(api, app, version, build);
    if (row && (row.attributes.expired || ["FAILED", "INVALID"].includes(row.attributes.processingState))) {
      throw new Error(`Build ${version} (${build}) is ${row.attributes.expired ? "expired" : row.attributes.processingState}`);
    }
    if (row?.attributes.processingState === "VALID") return row;
    console.error(`Waiting for build ${version} (${build}): ${row?.attributes.processingState ?? "not visible yet"}`);
    await pause(20_000);
  }
  throw new Error(`Timed out waiting for build ${version} (${build}). Check status before retrying.`);
}

function command(executable, args, options = {}) {
  try {
    return execFileSync(executable, args, {
      cwd: ROOT, stdio: [options.input != null ? "pipe" : "ignore", "pipe", "pipe"], maxBuffer: 16 * 1024 * 1024, ...options,
    });
  } catch (error) {
    throw new Error(`${executable} failed${error.status == null ? "" : ` (exit ${error.status})`}`);
  }
}

function plist(path, bytes) {
  return JSON.parse(command("plutil", ["-convert", "json", "-o", "-", bytes ? "-" : path], { input: bytes }));
}

function assertVersion(version, build) {
  if (!/^\d+\.\d+\.\d+$/.test(version ?? "") || !/^\d+(?:\.\d+){0,2}$/.test(build ?? "")) {
    throw new Error("Expected a three-component marketing version and a numeric build number");
  }
}

function verifyAppInfo(info, expected) {
  const { CFBundleShortVersionString: version, CFBundleVersion: build } = info;
  assertVersion(version, build);
  if (info.CFBundleIdentifier !== BUNDLE_ID || info.ITSAppUsesNonExemptEncryption !== false) {
    throw new Error("App bundle identifier or export compliance declaration is incorrect");
  }
  if (expected && (expected.version !== version || expected.build !== build)) {
    throw new Error("Exported IPA version or build differs from the archive");
  }
  return { version, build };
}

function verifyPrivacy(manifest) {
  if (manifest.NSPrivacyTracking !== false || !Array.isArray(manifest.NSPrivacyCollectedDataTypes)
      || manifest.NSPrivacyCollectedDataTypes.length !== 0 || !Array.isArray(manifest.NSPrivacyAccessedAPITypes)) {
    throw new Error("Invalid bundled privacy manifest");
  }
}

async function inspectArchive(archive) {
  if (!archive.endsWith(".xcarchive") || !(await stat(archive)).isDirectory()) {
    throw new Error("Expected an .xcarchive directory");
  }
  const applications = join(archive, "Products/Applications");
  const bundles = (await readdir(applications)).filter(name => name.endsWith(".app"));
  if (bundles.length !== 1) throw new Error("Archive must contain exactly one app bundle");
  const app = join(applications, bundles[0]);
  verifyPrivacy(plist(join(app, "PrivacyInfo.xcprivacy")));
  for (const path of await readdir(app, { recursive: true })) {
    if (/\.(gme|rav)$/i.test(path)) throw new Error("Archive contains bundled pen audio");
  }
  return verifyAppInfo(plist(join(app, "Info.plist")));
}

function inspectIpa(ipa, expected) {
  const entries = command("unzip", ["-Z1", ipa], { encoding: "utf8" }).trim().split("\n");
  const infoFiles = entries.filter(path => /^Payload\/[^/]+\.app\/Info\.plist$/.test(path));
  if (infoFiles.length !== 1 || entries.some(path => /\.(gme|rav)$/i.test(path))) {
    throw new Error("Exported IPA has unexpected app bundles or bundled pen audio");
  }
  const info = infoFiles[0];
  const bundle = dirname(info);
  verifyAppInfo(plist(info, command("unzip", ["-p", ipa, info])), expected);
  const manifest = `${bundle}/PrivacyInfo.xcprivacy`;
  verifyPrivacy(plist(manifest, command("unzip", ["-p", ipa, manifest])));
  if (!entries.includes(`${bundle}/_CodeSignature/CodeResources`)) {
    throw new Error("Exported IPA is missing its distribution signature");
  }
}

async function upload(api, app, archivePath) {
  const team = required("IOS_TEAM_ID", /^[A-Z0-9]{10}$/);
  const archive = resolve(archivePath);
  const { version, build } = await inspectArchive(archive);
  const [existing] = await buildsFor(api, app, version, build);
  if (existing) return waitForBuild(api, app, version, build);

  const folder = await mkdtemp(join(tmpdir(), "pen-library-asc-"));
  try {
    await chmod(folder, 0o700);
    const keyPath = join(folder, `AuthKey_${api.auth.id}.p8`);
    await writeFile(keyPath, api.auth.pem, { mode: 0o600, flag: "wx" });
    const options = join(folder, "ExportOptions.plist");
    await writeFile(options, `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>${team}</string>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>testFlightInternalTestingOnly</key><false/>
<key>uploadSymbols</key><true/>
</dict></plist>
`, { mode: 0o600 });
    const exportPath = join(folder, "export");
    console.error(`Cloud-signing ${version} (${build})`);
    await signingCommand("xcodebuild", [
      "-exportArchive", "-archivePath", archive, "-exportPath", exportPath, "-exportOptionsPlist", options,
      "-allowProvisioningUpdates", "-authenticationKeyPath", keyPath,
      "-authenticationKeyID", api.auth.id, "-authenticationKeyIssuerID", api.auth.issuer,
    ], [team, api.auth.id, api.auth.issuer, keyPath]);
    const ipas = (await readdir(exportPath)).filter(name => name.endsWith(".ipa"));
    if (ipas.length !== 1) throw new Error("Expected exactly one IPA from Xcode");
    const ipa = join(exportPath, ipas[0]);
    inspectIpa(ipa, { version, build });
    console.error(`Uploading ${version} (${build})`);
    await signingCommand("xcrun", [
      "altool", "--upload-app", "--type", "ios", "--file", ipa, "--apiKey", api.auth.id, "--apiIssuer", api.auth.issuer,
    ], [team, api.auth.id, api.auth.issuer, keyPath], { ...process.env, API_PRIVATE_KEYS_DIR: folder });
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
  return waitForBuild(api, app, version, build);
}

function signingCommand(executable, args, secrets, env = process.env) {
  return new Promise((resolveCommand, rejectCommand) => {
    execFile(executable, args, {
      cwd: ROOT, env, maxBuffer: 16 * 1024 * 1024, encoding: "utf8", signal: cancellation.signal,
    }, (error, stdout, stderr) => {
      if (!error) {
        resolveCommand();
        return;
      }
      let diagnostics = [stdout, stderr].filter(Boolean).join("\n");
      for (const secret of secrets) diagnostics = diagnostics.replaceAll(secret, "[redacted]");
      if (diagnostics) console.error(diagnostics.trim());
      rejectCommand(new Error(`${executable} failed. Check App Store Connect status before retrying.`));
    });
  });
}

function chooseEditable(rows, label) {
  const drafts = rows.filter(row => EDITABLE.has(state(row)));
  if (drafts.length !== 1) throw new Error(`Expected one editable ${label}, found ${drafts.length}`);
  return drafts[0];
}

async function upsertLocalization(api, type, parentName, parent, existing, locale, attributes) {
  const match = existing.find(row => row.attributes.locale === locale);
  if (match) return api.update(`/v1/${type}/${match.id}`, match, attributes);
  return api.create(`/v1/${type}`, type, { locale, ...attributes }, { [parentName]: link(parent) });
}

async function syncRating(api, info) {
  const rating = await api.get(`/v1/appInfos/${info.id}/ageRatingDeclaration`);
  // NONE leaves the computed all-ages rating in place.
  const flags = [
    "advertising", "datingAndRelationships", "gambling", "healthOrWellnessTopics", "lootBox",
    "messagingAndChat", "parentalControls", "ageAssurance", "sharedLocation", "socialMedia",
    "socialMediaAgeRestricted", "unrestrictedWebAccess", "userGeneratedContent",
  ];
  const intensities = [
    "alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
    "medicalOrTreatmentInformation", "profanityOrCrudeHumor", "sexualContentGraphicAndNudity",
    "sexualContentOrNudity", "horrorOrFearThemes", "matureOrSuggestiveThemes", "violenceCartoonOrFantasy",
    "violenceRealisticProlongedGraphicOrSadistic", "violenceRealistic",
    "ageRatingOverrideV2", "koreaAgeRatingOverride",
  ];
  await api.update(`/v1/ageRatingDeclarations/${rating.id}`, rating, {
    ...Object.fromEntries(flags.map(flag => [flag, false])),
    ...Object.fromEntries(intensities.map(field => [field, "NONE"])),
  });
}

async function setupDistribution(api, app) {
  const baseTerritory = { type: "territories", id: "USA" };
  const pricing = await api.optional(`${appPath(app)}/appPriceSchedule`);
  let manualPrices = { data: [] };
  if (pricing) {
    try {
      manualPrices = await api.request(`/v1/appPriceSchedules/${pricing.id}/manualPrices`, {
        query: { include: "appPricePoint", limit: 200 },
      });
    } catch (error) {
      if (error.status !== 404) throw error;
    }
  }
  const freePrice = point => /^0(?:\.0+)?$/.test(point.attributes.customerPrice);
  const freePointIds = new Set((manualPrices.included ?? []).filter(freePrice).map(point => point.id));
  if (!manualPrices.data.length
      || manualPrices.data.some(price => !freePointIds.has(price.relationships?.appPricePoint?.data?.id))) {
    const points = await api.list(`${appPath(app)}/appPricePoints`, { "filter[territory]": "USA", limit: 200 });
    const free = points.find(freePrice);
    if (!free) throw new Error("No free app price point found in the USA");
    const manualPrice = { type: "appPrices", id: "${freePrice}" };
    await api.create("/v1/appPriceSchedules", "appPriceSchedules", undefined, {
      app: link(app), baseTerritory: link(baseTerritory), manualPrices: { data: [manualPrice] },
    }, [{ ...manualPrice, relationships: { appPricePoint: link(free) } }]);
  }

  const excludedTerritories = new Set(["CHN"]); // China mainland requires an ICP filing.
  const availability = await api.optional(`${appPath(app)}/appAvailabilityV2`);
  if (!availability) {
    const territories = await api.list("/v1/territories", { limit: 200 });
    if (!territories.length) throw new Error("App Store Connect returned no territories");
    const records = territories.map(territory => ({
      type: "territoryAvailabilities", id: `\${${territory.id}}`,
      attributes: { available: !excludedTerritories.has(territory.id) },
      relationships: { territory: link(territory) },
    }));
    await api.create("/v2/appAvailabilities", "appAvailabilities", { availableInNewTerritories: false },
      { app: link(app), territoryAvailabilities: { data: records.map(ref) } }, records);
  } else {
    const records = await api.list(`/v2/appAvailabilities/${availability.id}/territoryAvailabilities`, {
      include: "territory", limit: 200,
    });
    for (const record of records) {
      const territoryId = record.relationships?.territory?.data?.id;
      const desired = territoryId ? !excludedTerritories.has(territoryId) : true;
      if (record.attributes.available !== desired) {
        await api.update(`/v1/territoryAvailabilities/${record.id}`, record, { available: desired });
      }
    }
  }
}

async function reviewDetails(api, app, version, versions) {
  const endpoint = "/v1/appStoreReviewDetails";
  const get = row => api.optional(`${versionPath(row)}/appStoreReviewDetail`);
  const existing = await get(version);
  const contacts = Object.fromEntries(Object.entries(CONTACT_FIELDS).map(([field, env]) =>
    [field, process.env[env]?.trim() || existing?.attributes?.[field]]));
  const incomplete = () => Object.keys(CONTACT_FIELDS).some(field => !contacts[field]);
  const sourceApp = process.env.IOS_REVIEW_CONTACT_SOURCE_APP_ID?.trim();
  if (sourceApp && !/^\d+$/.test(sourceApp)) throw new Error("Invalid IOS_REVIEW_CONTACT_SOURCE_APP_ID");

  if (incomplete()) {
    const previous = versions.filter(row => row.id !== version.id);
    if (sourceApp && sourceApp !== app.id) {
      previous.push(...await versionsFor(api, { id: sourceApp }));
    }
    for (const row of previous) {
      const detail = await get(row);
      for (const field of Object.keys(CONTACT_FIELDS)) contacts[field] ||= detail?.attributes?.[field];
      if (!incomplete()) break;
    }
  }
  if (incomplete()) throw new Error("Review contact is incomplete. Set IOS_REVIEW_CONTACT_* or provide a source app with review contact details");

  const attributes = {
    ...contacts, demoAccountRequired: false,
    notes: (await readFile(join(STORE, "app-review-notes.txt"), "utf8")).trim(),
  };
  if (existing) await api.update(`${endpoint}/${existing.id}`, existing, attributes);
  else await api.create(endpoint, "appStoreReviewDetails", attributes, { appStoreVersion: link(version) });
}

async function localScreenshots(locale, display) {
  const directory = join(STORE, "screenshots", locale, display);
  let names;
  try {
    names = await readdir(directory);
  } catch (error) {
    if (error.code === "ENOENT") return [];
    throw error;
  }
  return Promise.all(names.filter(name => /\.png$/i.test(name)).sort().map(async name => {
    const bytes = await readFile(join(directory, name));
    return { name, bytes, md5: createHash("md5").update(bytes).digest("hex") };
  }));
}

async function waitForScreenshot(api, path, image) {
  for (let attempt = 0; attempt < 60; attempt++) {
    const row = await api.get(path);
    const delivery = row.attributes.assetDeliveryState;
    if (delivery?.state === "FAILED") throw new Error(`Apple could not process ${image.name}`);
    if (delivery?.state === "COMPLETE") {
      if (row.attributes.sourceFileChecksum?.toLowerCase() !== image.md5) {
        throw new Error(`Apple returned a different checksum for ${image.name}`);
      }
      return row;
    }
    await pause(3000);
  }
  throw new Error(`Timed out waiting for Apple to process ${image.name}`);
}

async function uploadScreenshot(api, set, image) {
  const reserved = await api.create("/v1/appScreenshots", "appScreenshots",
    { fileName: image.name, fileSize: image.bytes.length }, { appScreenshotSet: link(set) });
  const path = `/v1/appScreenshots/${reserved.id}`;
  const operations = reserved.attributes.uploadOperations ?? [];
  let end = 0;
  for (const operation of operations.toSorted((a, b) => a.offset - b.offset)) {
    const url = new URL(operation.url);
    const { offset, length } = operation;
    if (url.protocol !== "https:" || url.username || url.password || operation.method !== "PUT"
        || offset !== end || !Number.isSafeInteger(length) || length <= 0 || offset + length > image.bytes.length) {
      throw new Error(`Invalid Apple upload operation for ${image.name}`);
    }
    end += length;
    let response;
    try {
      response = await fetch(url, {
        method: operation.method, redirect: "error", signal: requestSignal(60_000),
        headers: Object.fromEntries(operation.requestHeaders.map(header => [header.name, header.value])),
        body: image.bytes.subarray(offset, end),
      });
    } catch {
      throw new Error(`Screenshot upload request failed for ${image.name}`);
    }
    await response.body?.cancel();
    if (!response.ok) throw new Error(`Could not upload ${image.name} (HTTP ${response.status})`);
  }
  if (end !== image.bytes.length) throw new Error(`Incomplete Apple upload reservation for ${image.name}`);
  await api.update(path, reserved, { uploaded: true, sourceFileChecksum: image.md5 });
  return waitForScreenshot(api, path, image);
}

function screenshotMatches(row, image) {
  return row.attributes.fileName === image.name
    && row.attributes.sourceFileChecksum?.toLowerCase() === image.md5
    && row.attributes.assetDeliveryState?.state === "COMPLETE";
}

async function syncScreenshots(api, localization, locale) {
  const setsPath = `/v1/appStoreVersionLocalizations/${localization.id}/appScreenshotSets`;
  for (const [display, screenshotDisplayType] of Object.entries(DISPLAYS)) {
    const images = await localScreenshots(locale, display);
    if (!images.length) continue;

    const [existing] = await api.list(setsPath, { "filter[screenshotDisplayType]": screenshotDisplayType });
    const set = existing ?? await api.create("/v1/appScreenshotSets", "appScreenshotSets",
      { screenshotDisplayType }, { appStoreVersionLocalization: link(localization) });
    const path = `/v1/appScreenshotSets/${set.id}`;
    const remote = await api.list(`${path}/appScreenshots`);
    if (remote.length === images.length && remote.every((row, index) => screenshotMatches(row, images[index]))) {
      console.error(`Screenshots unchanged: ${locale}/${display}`);
      continue;
    }

    const matched = images.map(image => remote.find(row => screenshotMatches(row, image)));
    const obsolete = remote.filter(row => !matched.includes(row));
    // Apple limits the set to ten assets. Reuse matching entries and keep obsolete
    // assets until their replacements are complete whenever the set has room.
    const deleteAsset = row => api.request(`/v1/appScreenshots/${row.id}`, { method: "DELETE" });
    let occupied = remote.length;
    for (const [index, image] of images.entries()) {
      if (matched[index]) continue;
      if (occupied >= 10) {
        await deleteAsset(obsolete.shift());
        occupied--;
      }
      matched[index] = await uploadScreenshot(api, set, image);
      occupied++;
    }
    for (const row of obsolete) await deleteAsset(row);
    await api.request(`${path}/relationships/appScreenshots`, { method: "PATCH", body: { data: matched.map(ref) } });
    console.error(`Screenshots synced: ${locale}/${display}`);
  }
}

function validateStore(requireScreenshots = false) {
  execFileSync("python3", [
    "scripts/check_ios_store.py", ...(requireScreenshots ? ["--require-screenshots"] : []),
  ], { cwd: ROOT, stdio: ["ignore", process.stderr, process.stderr] });
}

async function sync(api, app, version, versions, locales, contentRights) {
  const infos = await api.list(`${appPath(app)}/appInfos`);
  const info = chooseEditable(infos, "App Info record");

  await reviewDetails(api, app, version, versions);
  const category = id => link({ type: "appCategories", id });
  await api.update(`/v1/appInfos/${info.id}`, info, undefined, {
    primaryCategory: category("UTILITIES"), secondaryCategory: category("EDUCATION"),
  });
  await api.update(appPath(app), app, { contentRightsDeclaration: contentRights });
  await api.update(versionPath(version), version, VERSION_ATTRIBUTES);
  await syncRating(api, info);

  const hasLiveVersion = versions.some(row => row.id !== version.id && LIVE.has(state(row)));
  const hasDistributionHistory = hasLiveVersion || versions.some(row => [
    "REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE",
  ].includes(state(row)));
  if (!hasDistributionHistory) await setupDistribution(api, app);

  const infoLocales = await api.list(`/v1/appInfos/${info.id}/appInfoLocalizations`);
  const listingsByLocale = new Map();
  for (const locale of locales) {
    const listing = JSON.parse(await readFile(join(STORE, `${locale}.json`), "utf8"));
    listingsByLocale.set(locale, listing);
    const { name, subtitle, privacyPolicyUrl } = listing;
    await upsertLocalization(api, "appInfoLocalizations", "appInfo", info, infoLocales, locale,
      { name, subtitle, privacyPolicyUrl });
  }
  // Creating an appInfoLocalization can auto-create the matching version localization in ASC.
  const versionLocales = await api.list(`${versionPath(version)}/appStoreVersionLocalizations`);
  for (const locale of locales) {
    const { description, keywords, promotionalText, marketingUrl, supportUrl, whatsNew } = listingsByLocale.get(locale);
    const localized = await upsertLocalization(api, "appStoreVersionLocalizations", "appStoreVersion",
      version, versionLocales, locale, {
        description, keywords, promotionalText, marketingUrl, supportUrl, ...(hasLiveVersion ? { whatsNew } : {}),
      });
    await syncScreenshots(api, localized, locale);
  }
  return { appId: app.id, version: version.attributes.versionString, versionId: version.id, locales };
}

async function editableVersion(api, app, versions, desiredVersion) {
  const matching = versions.find(row => row.attributes.versionString === desiredVersion);
  if (matching && EDITABLE.has(state(matching))) return matching;
  if (matching) throw new Error(`iOS ${desiredVersion} is in App Store state ${state(matching)}`);

  const drafts = versions.filter(row => EDITABLE.has(state(row)));
  if (drafts.length) {
    const draft = chooseEditable(drafts, "iOS version");
    // App Store Connect creates a placeholder version on new app records.
    if (versions.length === 1 && state(draft) === "PREPARE_FOR_SUBMISSION"
        && !await api.optional(`${versionPath(draft)}/build`)) {
      return api.update(versionPath(draft), draft, { versionString: desiredVersion });
    }
    throw new Error(`Editable App Store version ${draft.attributes.versionString} differs from ${desiredVersion}`);
  }
  return api.create("/v1/appStoreVersions", "appStoreVersions",
    { platform: "IOS", versionString: desiredVersion, ...VERSION_ATTRIBUTES }, { app: link(app) });
}

async function submitReview(api, app, version, submissions) {
  const matching = submissions.find(row => row.relationships?.appStoreVersionForReview?.data?.id === version.id);
  if (matching && matching.attributes.state !== "READY_FOR_REVIEW") return matching;
  if (!matching && submissions.some(row => row.attributes.state !== "READY_FOR_REVIEW")) {
    throw new Error("There is already an open iOS review submission for this app");
  }
  const drafts = submissions.filter(row => row.attributes.state === "READY_FOR_REVIEW");
  if (!matching && drafts.length > 1) throw new Error("Multiple iOS review drafts exist");
  const submission = matching ?? drafts[0] ?? await api.create("/v1/reviewSubmissions", "reviewSubmissions",
    { platform: "IOS" }, { app: link(app) });
  const path = `/v1/reviewSubmissions/${submission.id}`;
  const items = await api.list(`${path}/items`, { include: "appStoreVersion" });
  if (items.some(item => item.relationships?.appStoreVersion?.data?.id !== version.id)) {
    throw new Error("The review draft contains another version or review item");
  }
  if (!items.length) {
    await api.create("/v1/reviewSubmissionItems", "reviewSubmissionItems", undefined,
      { reviewSubmission: link(submission), appStoreVersion: link(version) });
  }
  return api.update(path, submission, { submitted: true });
}

async function release(api, app, versionNumber, buildNumber, submit, contentRights) {
  const [versions, submissions, builds] = await Promise.all([
    versionsFor(api, app), openSubmissions(api, app), buildsFor(api, app, versionNumber, buildNumber),
  ]);
  const [build] = builds;
  if (build?.attributes.processingState !== "VALID" || build.attributes.expired || build.attributes.usesNonExemptEncryption === true
      || build.attributes.buildAudienceType === "INTERNAL_ONLY") {
    throw new Error(`A valid distribution build for iOS ${versionNumber} (${buildNumber}) is required`);
  }

  const matching = versions.find(row => row.attributes.versionString === versionNumber);
  const inReview = matching && submissions.find(row => row.attributes.state !== "READY_FOR_REVIEW"
    && row.relationships?.appStoreVersionForReview?.data?.id === matching.id);
  if (inReview) {
    const attached = await api.get(`${versionPath(matching)}/build`);
    if (attached.id !== build.id) throw new Error("Open review submission is for a different build");
    return { appId: app.id, version: versionNumber, versionId: matching.id,
      build: buildNumber, buildId: build.id, submissionId: inReview.id, submissionState: inReview.attributes.state };
  }

  if (submit && submissions.some(row => row.attributes.state !== "READY_FOR_REVIEW")) {
    throw new Error("There is already an open iOS review submission for this app");
  }
  const version = await editableVersion(api, app, versions, versionNumber);
  const attached = await api.optional(`${versionPath(version)}/build`);
  if (attached?.id !== build.id) {
    await api.request(`${versionPath(version)}/relationships/build`, { method: "PATCH", body: link(build) });
  }
  const synced = await sync(api, app, version, versions, LOCALES, contentRights);
  const receipt = { ...synced, build: buildNumber, buildId: build.id };
  if (!submit) return receipt;
  const review = await submitReview(api, app, version, submissions);
  return { ...receipt, submissionId: review.id, submissionState: review.attributes.state };
}

async function main() {
  const [operation, ...args] = process.argv.slice(2);
  let locales = LOCALES;
  if (operation === "--help" || operation === "-h") {
    console.log(USAGE);
    return;
  }
  if (operation === "sync" && args.length) {
    locales = args[1]?.split(",") ?? [];
    if (args.length !== 2 || args[0] !== "--locales" || !locales.length
        || locales.some(locale => !LOCALES.includes(locale)) || new Set(locales).size !== locales.length) {
      throw new Error(USAGE);
    }
  } else if (operation === "release") {
    if (args.length < 2 || args.length > 3 || (args.length === 3 && args[2] !== "--submit")) throw new Error(USAGE);
    assertVersion(args[0], args[1]);
  } else if (!(["register-bundle-id", "status", "sync"].includes(operation) && args.length === 0)
           && !(operation === "upload" && args.length === 1)) {
    throw new Error(USAGE);
  }

  const submit = operation === "release" && args[2] === "--submit";
  const changesListing = operation === "sync" || operation === "release";
  if (changesListing) validateStore(submit);
  const api = new AppStoreConnect(await credentials());
  let output;
  if (operation === "register-bundle-id") {
    const entries = await api.list("/v1/bundleIds", { "filter[identifier]": BUNDLE_ID });
    output = entries[0] ?? await api.create("/v1/bundleIds", "bundleIds", {
      identifier: BUNDLE_ID, platform: "UNIVERSAL", name: APP_NAME,
    });
  } else {
    const app = await checkedApp(api);
    const contentRights = process.env.IOS_ASC_CONTENT_RIGHTS_DECLARATION?.trim() || app.attributes.contentRightsDeclaration;
    if (changesListing && !["DOES_NOT_USE_THIRD_PARTY_CONTENT", "USES_THIRD_PARTY_CONTENT"].includes(contentRights)) {
      throw new Error("Confirm the app’s content rights in App Store Connect or set IOS_ASC_CONTENT_RIGHTS_DECLARATION");
    }
    switch (operation) {
      case "status": {
        const [versions, builds, reviewSubmissions] = await Promise.all([
          versionsFor(api, app), buildsFor(api, app), openSubmissions(api, app),
        ]);
        output = { app, versions, builds, reviewSubmissions };
        break;
      }
      case "upload":
        output = await upload(api, app, args[0]);
        break;
      case "sync": {
        const versions = await versionsFor(api, app);
        output = await sync(api, app, chooseEditable(versions, "iOS version"), versions, locales, contentRights);
        break;
      }
      case "release":
        output = await release(api, app, args[0], args[1], submit, contentRights);
        break;
    }
  }
  console.log(JSON.stringify(output, null, 2));
}

try {
  await main();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
