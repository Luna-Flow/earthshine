import assert from "node:assert/strict";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import fs from "node:fs/promises";
import { createServer } from "node:http";
import { syncBuiltinESMExports } from "node:module";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { test } from "node:test";
import { Channel, Release, channelNotes, notesManifest } from "./release.mjs";
import { signWindowsUpdate, windowsManifest, windowsSignature } from "./windows-update.mjs";

async function server(t, respond) {
  const server = createServer(respond);
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  t.after(async () => {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  });
  return `http://127.0.0.1:${server.address().port}`;
}

test("public reads parse a successful JSON response", async t => {
  let requests = 0;
  const url = await server(t, (_request, response) => {
    requests++;
    response.writeHead(200, { "content-type": "application/json" });
    response.end(JSON.stringify({ version: "0.1.9" }));
  });
  assert.deepEqual(await new Release().publicJson(`${url}/latest.json`), { version: "0.1.9" });
  assert.equal(requests, 1);
});

for (const status of [404, 429, 503]) {
  test(`HTTP ${status} fails immediately without retrying`, async t => {
    let requests = 0;
    const url = await server(t, (_request, response) => {
      requests++;
      response.writeHead(status, { "retry-after": "0" });
      response.end("request failed");
    });
    await assert.rejects(new Release().publicJson(`${url}/latest.json`), new RegExp(`HTTP ${status}\\nrequest failed`));
    assert.equal(requests, 1);
  });
}

test("network failures propagate without retrying", async t => {
  const error = new TypeError("connection reset");
  const request = t.mock.method(globalThis, "fetch", async () => { throw error; });
  await assert.rejects(new Release().publicJson("http://localhost/latest.json"), actual => actual === error);
  assert.equal(request.mock.callCount(), 1);
});

test("the channel notes carry the manifest the downloads page reads", () => {
  const manifest = { version: "0.1.9", url: "https://example.com", platforms: { android: { url: "https://example.com/a.apk" } } };
  const notes = channelNotes(manifest);
  assert.deepEqual(notesManifest(notes), manifest);
  assert.deepEqual(notesManifest(notes.replaceAll("\n", "\r\n")), manifest);
  assert.equal(notesManifest("no manifest here"), undefined);
});

test("artifact checks preserve non-missing filesystem errors", async t => {
  const error = Object.assign(new Error("permission denied"), { code: "EACCES" });
  const mocked = t.mock.method(fs, "stat", async () => { throw error; });
  syncBuiltinESMExports();
  t.after(() => { mocked.mock.restore(); syncBuiltinESMExports(); });
  await assert.rejects(new Release().localArtifact({ file: "Earthshine.app.zip" }), actual => actual === error);
});

async function stampFixture(t) {
  const release = new Release();
  const repo = await fs.mkdtemp(join(tmpdir(), "earthshine-release-stamp-"));
  release.desktop = join(repo, "desktop");
  release.dist = join(release.desktop, "dist");
  t.after(() => fs.rm(repo, { recursive: true, force: true }));
  await fs.mkdir(join(release.desktop, "backend/ssh"), { recursive: true });
  await fs.writeFile(join(repo, "moon.mod"), 'name = "moonbitlang/openseek"\nversion = "0.8.2"\n');
  await fs.writeFile(join(release.desktop, "backend/ssh/version.mbt"), '///|\nconst CliRelease = "0.7.1"\n');
  return release;
}

test("stamp aligns Desktop versions while taking SSH's CLI version from the root manifest", async t => {
  const release = await stampFixture(t);
  // Each member with the sibling modules its manifest pins.
  const members = {
    backend: ["openseek_desktop"],
    app: ["openseek_desktop", "openseek_desktop/backend"],
    frontend: ["openseek_desktop"],
  };
  await fs.writeFile(join(release.desktop, "moon.mod"), 'name = "openseek_desktop"\nversion = "0.1.5"\n');
  for (const [member, pins] of Object.entries(members)) {
    await fs.mkdir(join(release.desktop, member), { recursive: true });
    const imports = pins.map(pin => `"${pin}@0.1.5"`).join(", ");
    await fs.writeFile(
      join(release.desktop, member, "moon.mod"),
      `name = "openseek_desktop/${member}"\nversion = "0.1.5"\nimport { ${imports} }\n`,
    );
  }
  await fs.writeFile(
    join(release.desktop, "proton.project.json"),
    JSON.stringify({ package: { version: "0.1.5" } }),
  );
  await release.stamp("0.2.0");
  assert.equal(await release.moduleVersion(), "0.2.0");
  for (const [member, pins] of Object.entries(members)) {
    const module = await fs.readFile(join(release.desktop, member, "moon.mod"), "utf8");
    assert.match(module, /^version = "0\.2\.0"$/m);
    for (const pin of pins) assert.ok(module.includes(`"${pin}@0.2.0"`), `${member} pins ${pin}`);
    assert.ok(!module.includes("@0.1.5"), `${member} keeps no stale pin`);
  }
  const config = JSON.parse(await fs.readFile(join(release.desktop, "proton.project.json"), "utf8"));
  assert.equal(config.package.version, "0.2.0");
  assert.equal(await fs.readFile(join(release.desktop, "backend/ssh/version.mbt"), "utf8"), '///|\nconst CliRelease = "0.8.2"\n');
  assert.match(await fs.readFile(join(release.desktop, "../moon.mod"), "utf8"), /^version = "0\.8\.2"$/m);
  await fs.writeFile(join(release.desktop, "../moon.mod"), 'version = "0.8.3"\n');
  await release.stamp("0.2.1");
  assert.equal(await fs.readFile(join(release.desktop, "backend/ssh/version.mbt"), "utf8"), '///|\nconst CliRelease = "0.8.3"\n');
  assert.equal(await release.moduleVersion(), "0.2.1");
});

for (const scenario of [
  { name: "missing CLI version", file: "../moon.mod", content: 'name = "moonbitlang/openseek"\n', error: /could not read CLI version/ },
  { name: "missing patch target", file: "backend/ssh/version.mbt", content: '///|\nconst Renamed = "0.7.1"\n', error: /expected one CliRelease constant/ },
]) {
  test(`stamp rejects ${scenario.name} instead of retaining a stale version`, async t => {
    const release = await stampFixture(t);
    await fs.writeFile(join(release.desktop, scenario.file), scenario.content);
    const source = join(release.desktop, "backend/ssh/version.mbt");
    const before = await fs.readFile(source, "utf8");
    await assert.rejects(release.stamp("0.2.0"), scenario.error);
    assert.equal(await fs.readFile(source, "utf8"), before);
  });
}

test("missing artifacts have a useful message and retain the filesystem cause", async t => {
  const error = Object.assign(new Error("no such file"), { code: "ENOENT" });
  const mocked = t.mock.method(fs, "stat", async () => { throw error; });
  syncBuiltinESMExports();
  t.after(() => { mocked.mock.restore(); syncBuiltinESMExports(); });
  await assert.rejects(new Release().localArtifact({ file: "Earthshine.app.zip" }), actual => {
    assert.match(actual.message, /artifact not found: .*Earthshine\.app\.zip/);
    assert.equal(actual.cause, error);
    return true;
  });
});


const ReleaseFiles = {
  "macos-arm64": "Earthshine.app.zip",
  "macos-arm64-dmg": "Earthshine.dmg",
  browser: "Earthshine.browser.tar.gz",
  android: "Earthshine-android.apk",
  "windows-x64": "Earthshine-windows-x64-setup.exe",
};
const GithubFiles = [...Object.values(ReleaseFiles), windowsManifest, windowsSignature];
const ChannelFiles = ["current.json", windowsManifest, windowsSignature, "latest.json"];
const { privateKey, publicKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048, publicKeyEncoding: { type: "spki", format: "pem" },
});

async function signFixture(release, version = "v0.1.9") {
  const target = release.windowsTarget(version);
  await signWindowsUpdate({ ...target, privateKey, path: join(release.dist, ReleaseFiles["windows-x64"]) });
}

function asset(name, bytes) {
  return { name, size: bytes.length, digest: `sha256:${createHash("sha256").update(bytes).digest("hex")}`, bytes };
}

// A release checkout with distinct bytes per artifact in dist/, publishing
// against an in-memory GitHub repository that `gh` writes and that public
// URLs (`fetch`) read the way clients do: only public releases serve assets.
async function githubFixture(t, { version = "0.1.9" } = {}) {
  const release = new Release();
  release.desktop = await fs.mkdtemp(join(tmpdir(), "earthshine-release-github-"));
  release.dist = join(release.desktop, "dist");
  await fs.mkdir(release.dist, { recursive: true });
  t.after(() => fs.rm(release.desktop, { recursive: true, force: true }));
  const checkout = { version };
  const build = async () => {
    for (const file of Object.values(ReleaseFiles)) {
      await fs.writeFile(join(release.dist, file), `built ${file} ${checkout.version}`);
    }
    await signFixture(release, `v${checkout.version}`);
  };
  t.mock.method(release, "moduleVersion", async () => checkout.version);
  t.mock.method(release, "repository", () => "owner/repo");
  t.mock.method(release, "env", name => {
    if (name === "EARTHSHINE_WINDOWS_UPDATE_PUBLIC_KEY") return publicKey;
    assert.equal(name, "GITHUB_SHA");
    return "0123456789abcdef";
  });
  await build();
  const releases = new Map();
  let latest;
  const github = args => {
    const [command, subcommand, tag] = args;
    const option = name => args.includes(name) ? args[args.indexOf(name) + 1] : undefined;
    if (command === "api") {
      const wanted = JSON.parse(args.at(-1).match(/== (".*")\)$/)[1]);
      return [...releases.values()].filter(release => release.tag_name === wanted)
        .map(({ assets, ...release }) => `${JSON.stringify({ ...release, assets: assets.map(({ bytes, ...asset }) => asset) })}\n`).join("");
    }
    const found = releases.get(tag);
    switch (subcommand) {
      case "create":
        assert.equal(found, undefined);
        releases.set(tag, {
          tag_name: tag, target_commitish: option("--target") ?? "main", draft: args.includes("--draft"),
          prerelease: args.includes("--prerelease"), body: option("--notes"), assets: [],
        });
        return "";
      case "upload": {
        assert.ok(args.includes("--clobber"));
        const uploaded = asset(basename(args[3]), readFileSync(args[3]));
        assert.ok(found.draft || tag === Channel || !found.assets.some(asset => asset.name === uploaded.name),
          "a public release's assets are never replaced");
        found.assets = [...found.assets.filter(asset => asset.name !== uploaded.name), uploaded];
        return "";
      }
      case "download": {
        const patterns = args.flatMap((arg, i) => args[i - 1] === "--pattern" ? [arg] : []);
        for (const asset of found.assets) {
          if (patterns.length === 0 || patterns.includes(asset.name)) {
            writeFileSync(join(option("--dir"), asset.name), asset.bytes);
          }
        }
        return "";
      }
      case "edit":
        if (option("--target")) {
          assert.ok(found.draft, "a public release's tag already exists");
          found.target_commitish = option("--target");
        }
        if (args.includes("--draft=false")) found.draft = false;
        if (args.includes("--latest")) {
          assert.ok(!found.prerelease);
          latest = tag;
        }
        if (option("--notes-file")) found.body = readFileSync(option("--notes-file"), "utf8");
        return "";
      default:
        assert.fail(`unexpected gh ${args.join(" ")}`);
    }
  };
  const gh = t.mock.method(release, "gh", github);
  const requests = [];
  t.mock.method(globalThis, "fetch", async url => {
    requests.push(url);
    const api = url.match(/^https:\/\/api\.github\.com\/repos\/owner\/repo\/releases\/tags\/(.+)$/);
    if (api) {
      const found = releases.get(api[1]);
      return found && !found.draft ? Response.json({ tag_name: found.tag_name, body: found.body }) : new Response("", { status: 404 });
    }
    const download = url.match(/^https:\/\/github\.com\/owner\/repo\/releases\/download\/([^/]+)\/(.+)$/);
    assert.ok(download, url);
    const found = releases.get(download[1]);
    const served = found && !found.draft && found.assets.find(asset => asset.name === download[2]);
    return served ? new Response(served.bytes) : new Response("Not Found", { status: 404 });
  });
  return { release, releases, gh, github, checkout, build, requests, latest: () => latest };
}

function publicRelease(tag, bytesFor = file => Buffer.from(`canonical ${file}`), files = ReleaseFiles) {
  return {
    tag_name: tag, target_commitish: "0123456789abcdef", draft: false,
    assets: Object.values(files).map(file => asset(file, bytesFor(file))),
  };
}

function draftFromDist(release, tag = "v0.1.9") {
  return { ...publicRelease(tag, file => readFileSync(join(release.dist, file)), GithubFiles), draft: true };
}

function ghCalls(gh, subcommand) {
  return gh.mock.calls.map(call => call.arguments[0]).filter(args => args[1] === subcommand);
}

function channelAsset(releases, file) {
  return JSON.parse(releases.get(Channel).assets.find(asset => asset.name === file).bytes);
}

test("upload attaches every artifact to a new draft tagged at the built commit", async t => {
  const { release, releases, gh } = await githubFixture(t);
  await release.run("upload", "v0.1.9");
  const [create] = ghCalls(gh, "create");
  assert.equal(create[create.indexOf("--target") + 1], "0123456789abcdef");
  assert.deepEqual(releases.get("v0.1.9").assets.map(asset => asset.name), GithubFiles);
  assert.equal(releases.get("v0.1.9").draft, true, "upload never makes a release public");
  assert.equal(releases.has(Channel), false, "upload never touches the update channel");

  // A retry of an unpublished release replaces the draft's provisional assets.
  await fs.writeFile(join(release.dist, "Earthshine.dmg"), "rebuilt DMG");
  await release.run("upload", "v0.1.9");
  assert.equal(ghCalls(gh, "create").length, 1);
  assert.equal(releases.get("v0.1.9").assets.find(asset => asset.name === "Earthshine.dmg").bytes.toString(), "rebuilt DMG");
});

test("upload refuses assets GitHub reports differently", async t => {
  const { release, releases, gh, github } = await githubFixture(t);
  releases.set("v0.1.9", { tag_name: "v0.1.9", draft: true, assets: [] });
  gh.mock.mockImplementation(args => {
    const result = github(args);
    if (args[1] === "upload" && basename(args[3]) === "Earthshine-android.apk") {
      releases.get("v0.1.9").assets.find(asset => asset.name === "Earthshine-android.apk").digest = `sha256:${"b".repeat(64)}`;
    }
    return result;
  });
  await assert.rejects(release.upload("v0.1.9"), /GitHub asset does not match the built artifact: android/);
});

test("upload moves an earlier commit's draft to the built commit before replacing its assets", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.9", { tag_name: "v0.1.9", target_commitish: "fedcba9876543210", draft: true, assets: [] });
  await release.upload("v0.1.9");
  const [edit] = ghCalls(gh, "edit");
  assert.equal(edit[edit.indexOf("--target") + 1], "0123456789abcdef");
  const uploads = gh.mock.calls.map(call => call.arguments[0]);
  assert.ok(uploads.indexOf(edit) < uploads.findIndex(args => args[1] === "upload"), "the target moves before any asset");
  assert.equal(releases.get("v0.1.9").target_commitish, "0123456789abcdef");
  assert.deepEqual(releases.get("v0.1.9").assets.map(asset => asset.name), GithubFiles);
});

test("upload refuses a public release built from another commit", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.9", { ...publicRelease("v0.1.9"), target_commitish: "fedcba9876543210" });
  await assert.rejects(release.upload("v0.1.9"),
    /v0\.1\.9 is public on GitHub from fedcba9876543210, not 0123456789abcdef/);
  assert.deepEqual(gh.mock.calls.map(call => call.arguments[0][0]), ["api"], "nothing is downloaded or changed");
  for (const file of Object.values(ReleaseFiles)) {
    assert.equal(await fs.readFile(join(release.dist, file), "utf8"), `built ${file} 0.1.9`);
  }
});

test("upload adopts a public release's assets instead of replacing them with a rebuild", async t => {
  const { release, releases, gh } = await githubFixture(t);
  const canonical = publicRelease("v0.1.9");
  const setup = canonical.assets.find(asset => asset.name === ReleaseFiles["windows-x64"]);
  await fs.writeFile(join(release.dist, setup.name), setup.bytes);
  await signFixture(release);
  for (const file of [windowsManifest, windowsSignature]) {
    canonical.assets.push(asset(file, await fs.readFile(join(release.dist, file))));
    await fs.writeFile(join(release.dist, file), "rebuilt on retry");
  }
  await fs.writeFile(join(release.dist, setup.name), "rebuilt installer");
  releases.set("v0.1.9", canonical);
  await release.upload("v0.1.9");
  assert.equal(ghCalls(gh, "create").length + ghCalls(gh, "upload").length, 0);
  for (const file of Object.values(ReleaseFiles)) {
    assert.equal(await fs.readFile(join(release.dist, file), "utf8"), `canonical ${file}`);
  }
});

test("publish makes the release public, then points a new update channel at it", async t => {
  const { release, releases, gh, latest } = await githubFixture(t);
  await release.run("upload", "v0.1.9");
  await release.run("publish", "v0.1.9");
  const published = releases.get("v0.1.9");
  assert.equal(published.draft, false);
  assert.equal(latest(), "v0.1.9", "the Desktop release is the repository's latest");
  const edits = gh.mock.calls.map(call => call.arguments[0]);
  assert.ok(edits.findIndex(args => args[1] === "edit" && args[2] === "v0.1.9") <
    edits.findIndex(args => args[2] === Channel), "the channel names only public assets");

  const channel = releases.get(Channel);
  assert.equal(channel.prerelease, true, "the channel can never become the latest release");
  assert.deepEqual(channel.assets.map(asset => asset.name), ChannelFiles, "the manifest goes last");
  const manifest = channelAsset(releases, "latest.json");
  const bytes = file => readFileSync(join(release.dist, file));
  const sha = file => createHash("sha256").update(bytes(file)).digest("hex");
  assert.deepEqual(manifest, {
    version: "0.1.9",
    url: "https://github.com/owner/repo/releases/tag/v0.1.9",
    platforms: Object.fromEntries(Object.entries(ReleaseFiles).map(([platform, file]) => [platform, {
      url: `https://github.com/owner/repo/releases/download/v0.1.9/${file}`, sha256: sha(file), size: bytes(file).length,
    }])),
  });
  assert.deepEqual(channelAsset(releases, "current.json"), { version: "0.1.9", sha256: sha(ReleaseFiles.browser) });
  assert.deepEqual(notesManifest(channel.body), manifest, "the downloads page reads the same manifest");
  for (const file of [windowsManifest, windowsSignature]) {
    assert.deepEqual(channel.assets.find(asset => asset.name === file).bytes, bytes(file));
  }
  // The version keeps its own copies, for a later rollback.
  for (const file of ["latest.json", "current.json"]) {
    assert.deepEqual(published.assets.find(asset => asset.name === file).bytes,
      channel.assets.find(asset => asset.name === file).bytes);
  }

  await release.run("verify", "v0.1.9");

  // A retried publish keeps the public release's assets and moves nothing else.
  await release.run("publish", "v0.1.9");
  assert.deepEqual(channelAsset(releases, "latest.json"), manifest);
});

test("verify refuses a channel that does not serve the checkout's release", async t => {
  const { release, releases } = await githubFixture(t);
  await release.run("upload", "v0.1.9");
  await release.run("publish", "v0.1.9");
  const channel = releases.get(Channel);
  const notes = channel.body;
  channel.body = channelNotes({});
  await assert.rejects(release.verify("v0.1.9"), /notes do not repeat its latest\.json/);
  channel.body = notes;
  const current = channel.assets.find(asset => asset.name === "current.json");
  const original = current.bytes;
  current.bytes = Buffer.from(JSON.stringify({ version: "browser-3.1", sha256: "a".repeat(64) }));
  await assert.rejects(release.verify("v0.1.9"), /current\.json version browser-3\.1 is not 0\.1\.9/);
  current.bytes = original;
  channel.assets = channel.assets.filter(asset => asset.name !== "latest.json");
  await assert.rejects(release.verify("v0.1.9"), /latest\.json failed: HTTP 404/);
});

test("public Windows channel authenticates the exact manifest and versioned installer", async t => {
  const { release } = await githubFixture(t);
  const version = "v0.1.9";
  const target = release.windowsTarget(version);
  const endpoint = `https://github.com/owner/repo/releases/download/${Channel}/windows-update.json`;
  const setup = await fs.readFile(join(release.dist, ReleaseFiles["windows-x64"]));
  const expected = { size: setup.length, sha256: createHash("sha256").update(setup).digest("hex") };
  const document = await fs.readFile(join(release.dist, windowsManifest));
  const signature = await fs.readFile(join(release.dist, windowsSignature));
  const assets = new Map([[endpoint, document], [endpoint + ".sig", signature], [target.url, setup]]);
  const requests = [];
  globalThis.fetch.mock.mockImplementation(async url => {
    requests.push(url);
    assert.ok(assets.has(url), url);
    return new Response(assets.get(url));
  });
  const check = () => release.verifyPublicWindowsUpdate(version, `download/${Channel}`, expected);
  await check();
  assert.deepEqual(requests, [endpoint, endpoint + ".sig", target.url]);
  assets.set(endpoint, document.toString("utf8").trim());
  await assert.rejects(check(), /Invalid Windows manifest signature/);
  assets.set(endpoint, document);
  assets.set(target.url, Buffer.concat([setup, Buffer.from("changed")]));
  await assert.rejects(check(), /installer digest or size mismatch/);
  assets.set(target.url, setup);
  const modified = JSON.parse(document);
  modified.platforms["win32-x64"].signature = "00";
  const bad = Buffer.from(JSON.stringify(modified));
  assets.set(endpoint, bad);
  assets.set(endpoint + ".sig", sign("sha256", bad, privateKey).toString("hex"));
  await assert.rejects(check(), /Invalid Windows installer signature/);
});

test("signing rejects a mismatched package key or missing private key", async t => {
  const { release } = await githubFixture(t);
  const target = { ...release.windowsTarget("v0.1.9"), path: join(release.dist, ReleaseFiles["windows-x64"]) };
  await assert.rejects(signWindowsUpdate(target), /EARTHSHINE_WINDOWS_UPDATE_PRIVATE_KEY/);
  const other = generateKeyPairSync("rsa", { modulusLength: 2048 });
  await assert.rejects(signWindowsUpdate({ ...target, privateKey: other.privateKey }), /does not match the packaged public key/);
});

for (const scenario of [
  { name: "a missing asset", change: assets => assets.filter(asset => asset.name !== "Earthshine-android.apk"), error: /has no Earthshine-android\.apk/ },
  { name: "an asset without a digest", change: assets => assets.map(asset => ({ ...asset, digest: null })), error: /no SHA-256 digest/ },
  { name: "an asset other than the built one", change: assets => assets.map(asset => asset.name === "Earthshine.dmg" ? { ...asset, size: 1 } : asset), error: /does not match the built artifact: macos-arm64-dmg/ },
  { name: "a missing updater signature", change: assets => assets.filter(asset => asset.name !== windowsSignature), error: /has no windows-update\.json\.sig/ },
]) {
  test(`publish refuses ${scenario.name} before making the release public`, async t => {
    const { release, releases, gh } = await githubFixture(t);
    const draft = draftFromDist(release);
    releases.set("v0.1.9", { ...draft, assets: scenario.change(draft.assets) });
    await assert.rejects(release.publish("v0.1.9"), scenario.error);
    assert.equal(ghCalls(gh, "edit").length, 0);
    assert.equal(releases.get("v0.1.9").draft, true);
    assert.equal(releases.has(Channel), false);
  });
}

test("publish carries the checkout's policy and rejects an invalid one before going public", async t => {
  const { release, releases, gh } = await githubFixture(t);
  releases.set("v0.1.9", draftFromDist(release));
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({ platforms: { "macos-arm64": { min_autoupdate_version: "v0.1.9" } } }),
  );
  await assert.rejects(release.publish("v0.1.9"), /invalid min_autoupdate_version/);
  assert.equal(ghCalls(gh, "edit").length, 0);
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({ platforms: { "macos-arm64": { min_autoupdate_version: "0.1.9", message: " Reinstall. " } } }),
  );
  await release.publish("v0.1.9");
  const entry = channelAsset(releases, "latest.json").platforms["macos-arm64"];
  assert.equal(entry.min_autoupdate_version, "0.1.9");
  assert.equal(entry.message, "Reinstall.");
});

test("rollback points the channel at an earlier release's own documents", async t => {
  const { release, releases, gh, checkout, build, latest } = await githubFixture(t, { version: "0.1.8" });
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({ platforms: { "macos-arm64": { min_autoupdate_version: "0.1.8" } } }),
  );
  await release.run("upload", "v0.1.8");
  await release.run("publish", "v0.1.8");
  const earlier = releases.get(Channel).assets.map(asset => [asset.name, asset.bytes]);
  checkout.version = "0.1.9";
  await build();
  await fs.writeFile(join(release.desktop, "release-policy.json"), "{}\n");
  await release.run("upload", "v0.1.9");
  await release.run("publish", "v0.1.9");
  assert.equal(channelAsset(releases, "latest.json").version, "0.1.9");

  const local = t.mock.method(release, "localArtifact");
  await release.run("rollback", "v0.1.8");
  assert.ok(local.mock.calls.every(call => call.arguments[1] !== undefined), "rollback reads no archives in dist/");
  assert.deepEqual(releases.get(Channel).assets.map(asset => [asset.name, asset.bytes]), earlier);
  assert.equal(channelAsset(releases, "latest.json").platforms["macos-arm64"].min_autoupdate_version, "0.1.8");
  assert.deepEqual(notesManifest(releases.get(Channel).body), channelAsset(releases, "latest.json"));
  assert.equal(latest(), "v0.1.8");
  assert.equal(ghCalls(gh, "upload").filter(args => args[2] === "v0.1.8").length, GithubFiles.length + 2,
    "the earlier release itself is not changed");
});

test("rollback refuses a release whose manifest names other bytes", async t => {
  const { release, releases } = await githubFixture(t);
  await release.run("upload", "v0.1.9");
  await release.run("publish", "v0.1.9");
  const target = releases.get("v0.1.9");
  const manifest = JSON.parse(target.assets.find(asset => asset.name === "latest.json").bytes);
  manifest.platforms.android.sha256 = "b".repeat(64);
  target.assets = [...target.assets.filter(asset => asset.name !== "latest.json"), asset("latest.json", Buffer.from(JSON.stringify(manifest)))];
  const before = releases.get(Channel).assets;
  await assert.rejects(release.rollback("v0.1.9"), /manifest digest for android/);
  assert.equal(releases.get(Channel).assets, before);
});

for (const scenario of [
  { name: "a version without a release", version: "v0.1.7", error: /v0\.1\.7 has no GitHub release/ },
  { name: "an unpublished draft", version: "v0.1.9", draft: true, error: /v0\.1\.9 is a draft and cannot be rolled back to/ },
  { name: "a release without update documents", version: "v0.1.9", error: /has no current\.json/ },
  { name: "something other than a Desktop version", version: "vbrowser-3.1", error: /invalid rollback version/ },
]) {
  test(`rollback refuses ${scenario.name}`, async t => {
    const { release, releases, gh } = await githubFixture(t);
    releases.set("v0.1.9", { ...draftFromDist(release), draft: scenario.draft ?? false });
    await assert.rejects(release.rollback(scenario.version), scenario.error);
    assert.equal(ghCalls(gh, "edit").length + ghCalls(gh, "upload").length, 0);
  });
}

test("release lookup finds drafts by tag and refuses ambiguous tags", t => {
  const release = new Release();
  t.mock.method(release, "repository", () => "owner/repo");
  const lines = [];
  const gh = t.mock.method(release, "gh", () => lines.join("\n"));
  assert.equal(release.githubRelease("v0.1.9"), undefined);
  const [args] = gh.mock.calls[0].arguments;
  assert.ok(args.includes("--paginate"), "drafts and older releases may be past the first page");
  assert.equal(args.at(-1), '.[] | select(.tag_name == "v0.1.9")');
  lines.push(JSON.stringify({ tag_name: "v0.1.9", draft: true, assets: [] }));
  assert.equal(release.githubRelease("v0.1.9").draft, true);
  lines.push(JSON.stringify({ tag_name: "v0.1.9", draft: false, assets: [] }));
  assert.throws(() => release.githubRelease("v0.1.9"), /2 GitHub releases are tagged v0\.1\.9/);
});

test("public verification follows redirects and hashes the downloaded bytes", async t => {
  const release = new Release();
  release.dist = await fs.mkdtemp(join(tmpdir(), "earthshine-download-"));
  t.after(() => fs.rm(release.dist, { recursive: true, force: true }));
  const bytes = Buffer.from("canonical release bytes");
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  let corrupt = false;
  const url = await server(t, (request, response) => {
    if (request.url === "/redirect") {
      response.writeHead(302, { location: "/object" });
      response.end();
    } else {
      response.writeHead(200, { "content-length": bytes.length });
      response.end(corrupt ? Buffer.alloc(bytes.length) : bytes);
    }
  });
  const manifest = { platforms: {} };
  for (const [platform, file] of Object.entries(ReleaseFiles)) {
    await fs.writeFile(join(release.dist, file), bytes);
    manifest.platforms[platform] = { url: `${url}/redirect`, sha256 };
  }
  await release.verifyDownloads(manifest);
  corrupt = true;
  await assert.rejects(release.verifyDownloads(manifest), /download digest mismatch/);
});

test("browser releases dist/'s archive alone, and a retry selects the same bytes again", async t => {
  const { release, releases, gh } = await githubFixture(t);
  await release.run("upload", "v0.1.9");
  await release.run("publish", "v0.1.9");
  const manifest = releases.get(Channel).assets.find(asset => asset.name === "latest.json");
  await fs.writeFile(join(release.dist, ReleaseFiles.browser), "console-only archive");
  const sha256 = createHash("sha256").update("console-only archive").digest("hex");

  await release.run("browser", "vbrowser-3.1");
  const browser = releases.get("vbrowser-3.1");
  assert.equal(browser.draft, false);
  assert.equal(browser.prerelease, true, "a console-only release never becomes the latest release");
  assert.deepEqual(browser.assets.map(asset => asset.name), [ReleaseFiles.browser, "current.json"]);
  assert.deepEqual(channelAsset(releases, "current.json"), { version: "browser-3.1", sha256 });
  assert.equal(releases.get(Channel).assets.find(asset => asset.name === "latest.json"), manifest,
    "a console release never touches the Desktop manifest");

  const uploads = ghCalls(gh, "upload").length;
  await release.run("browser", "vbrowser-3.1");
  assert.equal(ghCalls(gh, "upload").length, uploads + 1, "only the channel pointer is written again");
  await fs.writeFile(join(release.dist, ReleaseFiles.browser), "rebuilt archive");
  await assert.rejects(release.publishBrowser("vbrowser-3.1"), /does not match the built artifact: browser/);

  await assert.rejects(release.publishBrowser("v0.1.9"), /never a Desktop version/);
});

test("releasePolicy validates thresholds and trims messages", async t => {
  const release = new Release();
  release.desktop = await fs.mkdtemp(join(tmpdir(), "earthshine-release-policy-"));
  t.after(() => fs.rm(release.desktop, { recursive: true, force: true }));
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({
      platforms: {
        "macos-arm64": {
          min_autoupdate_version: "0.3.0",
          message: "  Download the new installer.  ",
        },
        "windows-x64": {
          message: "   ",
        },
      },
    }),
  );
  assert.deepEqual(await release.releasePolicy(), {
    "macos-arm64": {
      min_autoupdate_version: "0.3.0",
      message: "Download the new installer.",
    },
    "windows-x64": {},
  });
  for (const [bad, pattern] of [
    [{ platform: {} }, /unknown key: platform/],
    [{ platforms: { "macos-arm6": { min_autoupdate_version: "0.3.0" } } }, /unknown platform: macos-arm6/],
    [{ platforms: { "macos-arm64": { min_auto_update_version: "0.3.0" } } }, /unknown key: min_auto_update_version/],
    [{ platforms: { "windows-x64": { min_autoupdate_version: "0.3.0" } } }, /only supported for macos-arm64/],
    [{ platforms: { "macos-arm64": { min_autoupdate_version: "v0.3.0" } } }, /invalid min_autoupdate_version/],
    [{ platforms: { "macos-arm64": { min_autoupdate_version: "2147483648.0.0" } } }, /invalid min_autoupdate_version/],
  ]) {
    assert.throws(() => release.parseReleasePolicy(bad), pattern);
  }
});

test("verify checks checkout release policy against the live manifest", async t => {
  const release = new Release();
  release.desktop = await fs.mkdtemp(join(tmpdir(), "earthshine-release-verify-policy-"));
  release.dist = join(release.desktop, "dist");
  await fs.mkdir(release.dist, { recursive: true });
  t.after(() => fs.rm(release.desktop, { recursive: true, force: true }));
  t.mock.method(release, "moduleVersion", async () => "0.1.9");
  t.mock.method(release, "repository", () => "owner/repo");
  const bytes = Buffer.from("artifact");
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  for (const file of Object.values(ReleaseFiles)) await fs.writeFile(join(release.dist, file), bytes);
  await fs.writeFile(
    join(release.desktop, "release-policy.json"),
    JSON.stringify({ platforms: { "macos-arm64": { min_autoupdate_version: "0.1.9" } } }),
  );
  const manifest = {
    version: "0.1.9",
    platforms: Object.fromEntries(Object.entries(ReleaseFiles).map(([platform, file]) => [
      platform,
      { url: `https://example.com/v0.1.9/${file}`, sha256, size: bytes.length },
    ])),
  };
  t.mock.method(release, "publicJson", async () => manifest);
  await assert.rejects(release.verify("v0.1.9"), /manifest min_autoupdate_version for macos-arm64 is absent, expected 0\.1\.9/);
  // Clearing the checkout policy must also catch stale thresholds left in the live manifest.
  await fs.writeFile(join(release.desktop, "release-policy.json"), "{}\n");
  manifest.platforms["macos-arm64"].min_autoupdate_version = "0.1.9";
  await assert.rejects(release.verify("v0.1.9"), /manifest min_autoupdate_version for macos-arm64 is 0\.1\.9, expected absent/);
  delete manifest.platforms["macos-arm64"].min_autoupdate_version;
  manifest.platforms["macos-arm64"].message = "stale notice";
  await assert.rejects(release.verify("v0.1.9"), /manifest message for macos-arm64 is stale notice, expected absent/);
});
