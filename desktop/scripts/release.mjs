// Stamp, upload, and publish Earthshine releases on GitHub.
//
//   node scripts/release.mjs stamp X.Y.Z       stamp the version every packager builds from
//   node scripts/release.mjs upload [vX.Y.Z]   attach the checkout's artifacts to a draft GitHub release
//   node scripts/release.mjs publish [vX.Y.Z]  make the uploaded version public and point the update channel at it
//   node scripts/release.mjs verify [vX.Y.Z]   check the live release through its public URLs
//   node scripts/release.mjs rollback vX.Y.Z   point the update channel at an earlier public version again
//   node scripts/release.mjs status            print what the update channel points at
//   node scripts/release.mjs browser vbrowser-N.M  release dist/'s Browser archive alone
//
// Everything lives in GitHub Releases of GITHUB_REPOSITORY:
//
// - `vX.Y.Z` holds one Desktop release: one asset per file in Artifacts
//   below, Proton's signed Windows update pair, and the `latest.json` and
//   `current.json` generated for it. Its assets never change once public.
// - `vbrowser-N.M` is a console-only Browser release: the archive and its
//   `current.json`, published as a prerelease.
// - `update-channel` is one fixed prerelease whose assets are what installed
//   apps poll: `latest.json` (the Desktop and Android manifest),
//   `current.json` (the Browser bundle Android runs), and the Windows pair.
//   Publishing a release replaces them with that release's copies, so a
//   rollback is publishing an older release's copies again. Its notes repeat
//   `latest.json` in a `json` block for the downloads page, which can read
//   the GitHub API but not release assets (their redirect has no CORS).
//
// Clients address the channel by its tag, never through GitHub's "latest
// release": that moves to whichever non-prerelease is published last, and a
// CLI release or a hand-made one must not take updates over.
//
// upload, publish, rollback, and browser need GITHUB_REPOSITORY and a gh CLI
// whose token may write contents; upload and browser also need GITHUB_SHA, the
// commit a new release tags. verify and status need only GITHUB_REPOSITORY,
// and verify the checkout's archives in dist/. Signed Windows releases also
// require the packaged EARTHSHINE_WINDOWS_UPDATE_PUBLIC_KEY for verification.
// The private signing key is consumed only by windows-update.mjs when building
// the installer.

import { createHash } from "node:crypto";
import { createReadStream, existsSync } from "node:fs";
import { appendFile, mkdir, readFile, rm, stat, writeFile } from "node:fs/promises";
import { spawnSync } from "node:child_process";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { windowsManifest, windowsSignature, verifyWindowsInstaller, verifyWindowsManifest } from "./windows-update.mjs";

// Everything one release ships, in upload order. `file` is both the name in
// dist/ and the asset name in the version's GitHub release; `label` names the
// download in the release summary.
const Artifacts = [
  { platform: "macos-arm64", label: "Updater ZIP", file: "Earthshine.app.zip" },
  { platform: "macos-arm64-dmg", label: "Installer DMG", file: "Earthshine.dmg" },
  // The frontend Android runs; `current.json` selects it.
  { platform: "browser", label: "Browser bundle", file: "Earthshine.browser.tar.gz" },
  { platform: "android", label: "Android APK", file: "Earthshine-android.apk" },
  // Renamed from Proton's `earthshine-setup.exe` by the release workflow.
  { platform: "windows-x64", label: "Windows installer", file: "Earthshine-windows-x64-setup.exe" },
];
const Browser = Artifacts.find(artifact => artifact.platform === "browser");
const Windows = Artifacts.find(artifact => artifact.platform === "windows-x64");
// Proton's signed update pair. It is not a download of its own, so the
// manifest leaves it out; the channel serves it beside the manifest.
const WindowsMetadata = [{ file: windowsManifest }, { file: windowsSignature }];
const GithubArtifacts = [...Artifacts, ...WindowsMetadata];

// The fixed release whose assets installed apps poll.
export const Channel = "update-channel";
// The Desktop and Android manifest, and the Browser pointer, as named on
// every release that carries them.
const ManifestFile = "latest.json";
const CurrentFile = "current.json";

// The Desktop modules released under one version, relative to `desktop/`,
// each with the sibling modules its manifest pins.
const StampedModules = [
  { path: "moon.mod", pins: [] },
  { path: "backend/moon.mod", pins: ["openseek_desktop"] },
  { path: "app/moon.mod", pins: ["openseek_desktop", "openseek_desktop/backend"] },
  { path: "frontend/moon.mod", pins: ["openseek_desktop"] },
];

const Usage = `usage:
  node scripts/release.mjs stamp X.Y.Z
  node scripts/release.mjs upload [vX.Y.Z]
  node scripts/release.mjs publish [vX.Y.Z]
  node scripts/release.mjs verify [vX.Y.Z]
  node scripts/release.mjs rollback vX.Y.Z
  node scripts/release.mjs status
  node scripts/release.mjs browser vbrowser-N.M`;

// The update channel's notes: a short explanation, then `latest.json` as the
// first `json` block, which the downloads page reads through the GitHub API.
export function channelNotes(manifest) {
  return [
    "Installed Earthshine apps check this release for updates. Every release replaces its assets and these notes;",
    "do not edit them by hand. Downloads are on the release each entry links to.",
    "",
    "```json",
    JSON.stringify(manifest, null, 2),
    "```",
    "",
  ].join("\n");
}

// The manifest a channel's notes carry, or undefined.
export function notesManifest(notes) {
  const block = notes?.match(/```json\r?\n([\s\S]*?)\r?\n```/)?.[1];
  return block === undefined ? undefined : JSON.parse(block);
}

export class Release {
  constructor() {
    this.desktop = fileURLToPath(new URL("../", import.meta.url));
    this.dist = join(this.desktop, "dist");
  }

  env(name) {
    const value = process.env[name];
    if (!value) throw new Error(`set ${name}`);
    return value;
  }

  repository() {
    return this.env("GITHUB_REPOSITORY");
  }

  gh(args) {
    const result = spawnSync("gh", args, { cwd: this.desktop, encoding: "utf8" });
    if (result.error) throw result.error;
    if (result.status !== 0) throw new Error(`gh ${args.slice(0, 2).join(" ")} failed: ${result.stderr.trim()}`);
    return result.stdout;
  }

  // The release behind a version tag, draft or public. A draft has no tag
  // until it is published, so the tags endpoint cannot find it; scan the
  // repository's releases instead.
  githubRelease(version) {
    const found = this.gh(["api", "--paginate", `repos/${this.repository()}/releases?per_page=100`,
      "--jq", `.[] | select(.tag_name == ${JSON.stringify(version)})`])
      .split("\n").filter(line => line.trim()).map(line => JSON.parse(line));
    if (found.length > 1) throw new Error(`${found.length} GitHub releases are tagged ${version}`);
    return found[0];
  }

  // The asset GitHub serves for an artifact: present, with the digest GitHub
  // computed on upload, and, when the checkout holds the artifact, the very
  // bytes the checkout holds.
  githubAsset(release, artifact, local) {
    const matches = release.assets.filter(asset => asset.name === artifact.file);
    if (matches.length > 1) throw new Error(`GitHub release ${release.tag_name} has more than one ${artifact.file}`);
    const [asset] = matches;
    if (!asset) throw new Error(`GitHub release ${release.tag_name} has no ${artifact.file}`);
    const sha256 = asset.digest?.match(/^sha256:([0-9a-f]{64})$/)?.[1];
    if (!sha256) throw new Error(`GitHub reports no SHA-256 digest for ${asset.name}`);
    if (!Number.isSafeInteger(asset.size) || asset.size < 0) {
      throw new Error(`GitHub reports no valid size for ${asset.name}`);
    }
    if (local && (asset.size !== local.size || sha256 !== local.sha256)) {
      throw new Error(`GitHub asset does not match the built artifact: ${artifact.platform ?? artifact.file}`);
    }
    return { file: asset.name, size: asset.size, sha256 };
  }

  async moduleVersion() {
    const module = await readFile(join(this.desktop, "moon.mod"), "utf8");
    const match = module.match(/^version = "([^"]+)"$/m);
    if (!match) throw new Error("could not read version from moon.mod");
    return match[1];
  }

  async checkoutVersion(version) {
    const checkout = `v${await this.moduleVersion()}`;
    if (version !== checkout) {
      throw new Error(`${version} does not match checkout version ${checkout}; use rollback for an already-published version`);
    }
    return version;
  }

  async digest(path) {
    const hash = createHash("sha256");
    for await (const chunk of createReadStream(path)) hash.update(chunk);
    return hash.digest("hex");
  }

  async localArtifact(artifact, dir = this.dist) {
    const path = join(dir, artifact.file);
    const size = await stat(path).then(info => info.size, error => {
      if (error.code === "ENOENT") throw new Error(`artifact not found: ${path}`, { cause: error });
      throw error;
    });
    return { path, size, sha256: await this.digest(path) };
  }

  // The public URL of a release's asset, and of its page.
  assetUrl(tag, file) {
    return `https://github.com/${this.repository()}/releases/download/${tag}/${file}`;
  }

  pageUrl(tag) {
    return `https://github.com/${this.repository()}/releases/tag/${tag}`;
  }

  // A public JSON document, read the way a client reads it. Fail on the first
  // request error; operators can rerun the release job.
  async publicJson(url) {
    const response = await fetch(url);
    const text = await response.text();
    if (!response.ok) throw new Error(`GET ${url} failed: HTTP ${response.status}\n${text}`);
    return JSON.parse(text);
  }

  async stamp(version) {
    if (!/^\d+\.\d+\.\d+$/.test(version)) {
      throw new Error(`release version must be three dot-separated numbers: ${version}`);
    }
    // SSH downloads the CLI release, which has its own version in the root manifest.
    const manifest = await readFile(join(this.desktop, "..", "moon.mod"), "utf8");
    const cliVersion = manifest.match(/^version = "([^"]+)"$/m)?.[1];
    if (!cliVersion) throw new Error("could not read CLI version from root moon.mod");
    const path = join(this.desktop, "backend/ssh/version.mbt");
    const source = await readFile(path, "utf8");
    const declaration = /^const CliRelease = "[^"\r\n]*"$/gm;
    if ([...source.matchAll(declaration)].length !== 1) {
      throw new Error("expected one CliRelease constant in backend/ssh/version.mbt");
    }
    await writeFile(path, source.replace(declaration, () => `const CliRelease = ${JSON.stringify(cliVersion)}`));
    // The Desktop modules are released together. Keep their versions and the
    // workspace dependency pins between them on the same value.
    for (const { path, pins } of StampedModules) {
      const modulePath = join(this.desktop, path);
      let module = await readFile(modulePath, "utf8");
      if (!/^version = "[^"]+"$/m.test(module)) throw new Error(`${path} has no version line`);
      module = module.replace(/^version = "[^"]+"$/m, `version = "${version}"`);
      for (const pin of pins) {
        const pinned = new RegExp(`"${pin}@[^"]+"`);
        if (!pinned.test(module)) throw new Error(`${path} has no ${pin} dependency`);
        module = module.replace(pinned, `"${pin}@${version}"`);
      }
      await writeFile(modulePath, module);
    }
    const configPath = join(this.desktop, "proton.project.json");
    const config = JSON.parse(await readFile(configPath, "utf8"));
    config.package.version = version;
    await writeFile(configPath, `${JSON.stringify(config, null, 2)}\n`);
    for (const { path, pins } of StampedModules) {
      const module = await readFile(join(this.desktop, path), "utf8");
      if (!module.includes(`version = "${version}"`)) {
        throw new Error(`${path} did not take the version`);
      }
      for (const pin of pins) {
        if (!module.includes(`"${pin}@${version}"`)) {
          throw new Error(`${path} did not take the ${pin} dependency`);
        }
      }
    }
    if (JSON.parse(await readFile(configPath, "utf8")).package.version !== version) {
      throw new Error("proton.project.json did not take the version");
    }
    console.log(`stamped ${version}`);
  }

  async upload(version) {
    await this.checkoutVersion(version);
    const repository = this.repository();
    const commit = this.env("GITHUB_SHA");
    let release = this.githubRelease(version);
    if (release && !release.draft) {
      // Publish makes the release public before it moves the update channel,
      // so a public release may never have reached the channel. A run from a
      // newer commit that resolved the same version must not adopt the older
      // assets: that would ship this commit's version without its changes.
      if (release.target_commitish !== commit) {
        throw new Error(`${version} is public on GitHub from ${release.target_commitish}, not ${commit}; ` +
          `publish it by re-running the run that built it, or release this commit under an unused version`);
      }
      // A public release serves its assets under immutable URLs that CDNs may
      // already cache. A retry after that point adopts those bytes instead of
      // replacing them with a nondeterministic rebuild.
      console.log(`${version} is already public on GitHub; reusing its assets`);
      this.gh(["release", "download", version, "--repo", repository, "--dir", this.dist, "--clobber",
        ...GithubArtifacts.flatMap(artifact => ["--pattern", artifact.file])]);
      for (const artifact of GithubArtifacts) this.githubAsset(release, artifact, await this.localArtifact(artifact));
    } else {
      // Until the release is public, a retry replaces the provisional assets
      // of an earlier attempt, and the tag it will create follows them to
      // this run's commit.
      if (!release) {
        this.gh(["release", "create", version, "--repo", repository, "--draft",
          "--target", commit, "--title", `Earthshine ${version}`,
          "--notes", `Earthshine ${version}.`]);
      } else if (release.target_commitish !== commit) {
        this.gh(["release", "edit", version, "--repo", repository, "--target", commit]);
      }
      for (const artifact of GithubArtifacts) {
        const local = await this.localArtifact(artifact);
        this.gh(["release", "upload", version, local.path, "--repo", repository, "--clobber"]);
      }
      release = this.githubRelease(version);
      for (const artifact of GithubArtifacts) {
        this.githubAsset(release, artifact, await this.localArtifact(artifact));
        console.log(`${artifact.file} verified on GitHub`);
      }
    }
    await this.verifyLocalWindowsUpdate(version);
    console.log(`${version} is ready to publish`);
  }

  // The manifest clients parse: the version, its release page, and per
  // platform the versioned asset URL, digest, size, and upgrade policy.
  manifest(version, platforms) {
    return {
      version: version.replace(/^v/, ""),
      url: this.pageUrl(version),
      platforms: Object.fromEntries(Object.entries(platforms).map(([platform, { file, sha256, size, ...policy }]) =>
        [platform, { url: this.assetUrl(version, file), sha256, size, ...policy }])),
    };
  }

  // A fresh directory under dist/ for the documents one publish writes.
  async channelDir() {
    const dir = join(this.dist, "channel");
    await rm(dir, { recursive: true, force: true });
    await mkdir(dir, { recursive: true });
    return dir;
  }

  async writeJson(dir, file, value) {
    const path = join(dir, file);
    await writeFile(path, `${JSON.stringify(value, null, 2)}\n`);
    return { file, path, size: (await stat(path)).size, sha256: await this.digest(path) };
  }

  // Attach generated documents to a version's own release. A draft takes
  // them as they are; a public release (a retried publish) keeps the copies
  // it has, which must be the same bytes.
  recordOnRelease(release, documents) {
    for (const document of documents) {
      const existing = release.assets.find(asset => asset.name === document.file);
      if (release.draft || !existing) {
        this.gh(["release", "upload", release.tag_name, document.path, "--repo", this.repository(), "--clobber"]);
      } else {
        this.githubAsset(release, document, document);
      }
    }
  }

  // Replace the update channel's assets with `files` (paths whose basename is
  // the asset name), creating the channel on the first publish. The manifest
  // goes last, so a client never finds it ahead of what it names. Each
  // replacement leaves a moment without the asset, which clients read as
  // "no update".
  updateChannel(files, { notes } = {}) {
    const repository = this.repository();
    if (!this.githubRelease(Channel)) {
      // A prerelease can never become the repository's latest release.
      this.gh(["release", "create", Channel, "--repo", repository, "--prerelease",
        "--title", "Update channel", "--notes", channelNotes({})]);
    }
    for (const path of files) this.gh(["release", "upload", Channel, path, "--repo", repository, "--clobber"]);
    if (notes !== undefined) this.gh(["release", "edit", Channel, "--repo", repository, "--notes-file", notes]);
  }

  // Make a Desktop version public and point the channel at it. The runner
  // generates the manifest from the filenames, SHA-256 digests and sizes
  // GitHub reports, after checking them against the checkout's archives.
  async publish(version) {
    await this.checkoutVersion(version);
    const release = this.githubRelease(version);
    if (!release) throw new Error(`${version} has no GitHub release`);
    const policy = await this.releasePolicy();
    const platforms = {};
    for (const artifact of Artifacts) {
      const served = this.githubAsset(release, artifact, await this.localArtifact(artifact));
      platforms[artifact.platform] = { ...served, ...(policy[artifact.platform] ?? {}) };
    }
    for (const metadata of WindowsMetadata) {
      this.githubAsset(release, metadata, await this.localArtifact(metadata));
    }
    await this.verifyLocalWindowsUpdate(version);

    const manifest = this.manifest(version, platforms);
    const dir = await this.channelDir();
    const current = await this.writeJson(dir, CurrentFile,
      { version: version.replace(/^v/, ""), sha256: platforms[Browser.platform].sha256 });
    const latest = await this.writeJson(dir, ManifestFile, manifest);
    this.recordOnRelease(release, [current, latest]);
    // The manifest sends clients to these assets, which anonymous clients can
    // only download once the release is public. Marking it latest points the
    // repository's front page at the Desktop release clients now get.
    this.gh(["release", "edit", version, "--repo", this.repository(), "--draft=false", "--latest"]);
    const notes = join(dir, "notes.md");
    await writeFile(notes, channelNotes(manifest));
    this.updateChannel([
      current.path,
      ...WindowsMetadata.map(({ file }) => join(this.dist, file)),
      latest.path,
    ], { notes });
    console.log(JSON.stringify(manifest, null, 2));
  }

  // Point the channel at an earlier public Desktop release again, with the
  // documents generated when it was published. The bytes they name are
  // checked against what GitHub reports for that release first.
  async rollback(version) {
    if (!/^v\d+\.\d+\.\d+$/.test(version)) throw new Error(`invalid rollback version: ${version}`);
    const release = this.githubRelease(version);
    if (!release) throw new Error(`${version} has no GitHub release`);
    if (release.draft) throw new Error(`GitHub release ${version} is a draft and cannot be rolled back to`);
    const channelFiles = [CurrentFile, ...WindowsMetadata.map(({ file }) => file), ManifestFile];
    for (const file of channelFiles) this.githubAsset(release, { file });
    const dir = await this.channelDir();
    this.gh(["release", "download", version, "--repo", this.repository(), "--dir", dir, "--clobber",
      ...channelFiles.flatMap(file => ["--pattern", file])]);
    for (const file of channelFiles) {
      this.githubAsset(release, { file }, await this.localArtifact({ file }, dir));
    }
    const manifest = JSON.parse(await readFile(join(dir, ManifestFile), "utf8"));
    const platforms = {};
    for (const artifact of Artifacts) {
      const { min_autoupdate_version, message } = manifest.platforms?.[artifact.platform] ?? {};
      platforms[artifact.platform] = {
        ...this.githubAsset(release, artifact),
        ...(min_autoupdate_version === undefined ? {} : { min_autoupdate_version }),
        ...(message === undefined ? {} : { message }),
      };
    }
    this.verifyManifest(manifest, version, platforms);
    const current = JSON.parse(await readFile(join(dir, CurrentFile), "utf8"));
    this.verifyCurrent(current, version.replace(/^v/, ""), platforms[Browser.platform].sha256);
    // Authenticate the signed pair before the channel serves it again.
    await this.verifyPublicWindowsUpdate(version, `download/${version}`, platforms[Windows.platform]);

    this.gh(["release", "edit", version, "--repo", this.repository(), "--latest"]);
    const notes = join(dir, "notes.md");
    await writeFile(notes, channelNotes(manifest));
    this.updateChannel(channelFiles.map(file => join(dir, file)), { notes });
    console.log(JSON.stringify(manifest, null, 2));
  }

  // A Browser release without a Desktop release: the archive goes on its own
  // prerelease, and the channel's `current.json` selects it. A retry adopts an
  // already public archive only when it holds dist/'s bytes.
  async publishBrowser(version) {
    if (!/^vbrowser-[0-9]+\.[0-9]+$/.test(version)) {
      throw new Error(`Browser-only versions are vbrowser-<run>.<attempt>, never a Desktop version: ${version}`);
    }
    const repository = this.repository();
    const browser = await this.localArtifact(Browser);
    let release = this.githubRelease(version);
    if (!release) {
      this.gh(["release", "create", version, "--repo", repository, "--draft", "--prerelease",
        "--target", this.env("GITHUB_SHA"), "--title", `Earthshine Browser ${version}`,
        "--notes", `Earthshine Browser bundle ${version}, for the Android app.`]);
      release = this.githubRelease(version);
    }
    if (release.draft) this.gh(["release", "upload", version, browser.path, "--repo", repository, "--clobber"]);
    release = this.githubRelease(version);
    this.githubAsset(release, Browser, browser);
    const bare = version.replace(/^v/, "");
    const dir = await this.channelDir();
    const current = await this.writeJson(dir, CurrentFile, { version: bare, sha256: browser.sha256 });
    this.recordOnRelease(release, [current]);
    if (release.draft) this.gh(["release", "edit", version, "--repo", repository, "--draft=false"]);
    this.updateChannel([current.path]);
    await this.verifyBrowser(bare, browser);
    const summary = [
      `## Browser release ${version}`,
      "",
      `- ${Browser.label}: ${this.assetUrl(version, Browser.file)}`,
      `- ${Browser.label} SHA-256: \`${browser.sha256}\``,
      "",
    ].join("\n");
    console.log(summary);
    if (process.env.GITHUB_STEP_SUMMARY) await appendFile(process.env.GITHUB_STEP_SUMMARY, summary);
  }

  windowsTarget(version) {
    return {
      version: version.replace(/^v/, ""),
      url: `https://github.com/${this.repository()}/releases/download/${version}/${Windows.file}`,
      publicKey: this.env("EARTHSHINE_WINDOWS_UPDATE_PUBLIC_KEY"),
    };
  }

  async verifyLocalWindowsUpdate(version) {
    const target = this.windowsTarget(version);
    const entry = verifyWindowsManifest(await readFile(join(this.dist, windowsManifest)),
      await readFile(join(this.dist, windowsSignature), "utf8"), target);
    await verifyWindowsInstaller(createReadStream(join(this.dist, Windows.file)), entry, target.publicKey);
  }

  async verifyPublicWindowsUpdate(version, channel, expected) {
    const base = `https://github.com/${this.repository()}/releases/${channel}`;
    const get = async url => {
      const response = await fetch(url);
      if (!response.ok) throw new Error(`GET ${url} failed: HTTP ${response.status}`);
      return response;
    };
    const target = this.windowsTarget(version);
    const document = Buffer.from(await (await get(`${base}/${windowsManifest}`)).arrayBuffer());
    const signature = await (await get(`${base}/${windowsSignature}`)).text();
    const entry = verifyWindowsManifest(document, signature, target);
    if (entry.sha256 !== expected.sha256 || entry.size !== expected.size) {
      throw new Error("Windows update points to a different installer than the release");
    }
    await verifyWindowsInstaller((await get(entry.url)).body, entry, target.publicKey);
  }

  // Validate and normalize per-platform upgrade policy (`min_autoupdate_version`,
  // `message`) before touching any release pointer.
  parseReleasePolicy(raw) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
      throw new Error("release-policy.json must be a JSON object");
    }
    for (const key of Object.keys(raw)) {
      if (key !== "platforms") {
        throw new Error(`release-policy.json has unknown key: ${key}`);
      }
    }
    if (raw.platforms === undefined) return {};
    if (!raw.platforms || typeof raw.platforms !== "object" || Array.isArray(raw.platforms)) {
      throw new Error("release-policy.json platforms must be a JSON object");
    }
    const knownPlatforms = new Set(Artifacts.map(artifact => artifact.platform));
    const allowedPolicyKeys = new Set(["min_autoupdate_version", "message"]);
    const semverPattern = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
    const platforms = {};
    for (const [platform, entry] of Object.entries(raw.platforms)) {
      if (!knownPlatforms.has(platform)) {
        throw new Error(`release-policy.json references unknown platform: ${platform}`);
      }
      if (!entry || typeof entry !== "object" || Array.isArray(entry)) {
        throw new Error(`release-policy.json platforms.${platform} must be a JSON object`);
      }
      for (const key of Object.keys(entry)) {
        if (!allowedPolicyKeys.has(key)) {
          throw new Error(`release-policy.json platforms.${platform} has unknown key: ${key}`);
        }
      }
      const next = {};
      if (entry.min_autoupdate_version !== undefined && entry.min_autoupdate_version !== null) {
        if (platform !== "macos-arm64") {
          throw new Error(
            `min_autoupdate_version is only supported for macos-arm64 (got ${platform}; installed Windows uses its signed Proton update channel)`,
          );
        }
        if (
          typeof entry.min_autoupdate_version !== "string" ||
          !semverPattern.test(entry.min_autoupdate_version) ||
          entry.min_autoupdate_version.split(".").some(part => Number(part) > 2147483647)
        ) {
          throw new Error(`release-policy.json platforms.${platform} has an invalid min_autoupdate_version: ${entry.min_autoupdate_version}`);
        }
        next.min_autoupdate_version = entry.min_autoupdate_version;
      }
      if (entry.message !== undefined && entry.message !== null) {
        if (typeof entry.message !== "string") {
          throw new Error(`release-policy.json platforms.${platform}.message must be a string`);
        }
        const trimmed = entry.message.trim();
        if (trimmed) next.message = trimmed;
      }
      platforms[platform] = next;
    }
    return platforms;
  }

  // Optional per-platform upgrade policy checked into `desktop/release-policy.json`
  // so scheduled daily releases carry breaking-change thresholds forward.
  async releasePolicy() {
    const policyPath = join(this.desktop, "release-policy.json");
    if (!existsSync(policyPath)) return {};
    return this.parseReleasePolicy(JSON.parse(await readFile(policyPath, "utf8")));
  }

  // The API must have published exactly the requested platforms, each at its
  // versioned file with the digest GitHub reported. Older manifests omit size.
  verifyManifest(manifest, version, platforms) {
    if (manifest?.version !== version.replace(/^v/, "")) {
      throw new Error(`manifest version ${manifest?.version} is not ${version}`);
    }
    const published = Object.keys(manifest.platforms ?? {}).sort().join(" ");
    const requested = Object.keys(platforms).sort().join(" ");
    if (published !== requested) throw new Error(`manifest platforms "${published}" are not "${requested}"`);
    for (const [platform, { file, sha256, size, min_autoupdate_version, message }] of Object.entries(platforms)) {
      const entry = manifest.platforms[platform];
      if (entry.sha256 !== sha256) throw new Error(`manifest digest for ${platform} is not ${sha256}`);
      if (entry.size !== undefined && entry.size !== size) {
        throw new Error(`manifest size for ${platform} is not ${size} bytes`);
      }
      if (!entry.url.endsWith(`/${version}/${file}`)) throw new Error(`manifest URL for ${platform} is not ${file}: ${entry.url}`);
      const actualMin = entry.min_autoupdate_version ?? undefined;
      if (actualMin !== min_autoupdate_version) {
        throw new Error(
          `manifest min_autoupdate_version for ${platform} is ${actualMin ?? "absent"}, expected ${min_autoupdate_version ?? "absent"}`,
        );
      }
      const actualMessage = entry.message ?? undefined;
      if (actualMessage !== message) {
        throw new Error(
          `manifest message for ${platform} is ${actualMessage ?? "absent"}, expected ${message ?? "absent"}`,
        );
      }
    }
  }

  verifyCurrent(current, bare, sha256) {
    if (current?.version !== bare) throw new Error(`browser current.json version ${current?.version} is not ${bare}`);
    if (current.sha256 !== sha256) throw new Error(`browser current.json digest for ${bare} is not ${sha256}`);
  }

  // The channel's Browser pointer and the archive it names, as Android
  // downloads them.
  async verifyBrowser(bare, browser) {
    const current = await this.publicJson(this.assetUrl(Channel, CurrentFile));
    this.verifyCurrent(current, bare, browser.sha256);
    await this.verifyDownload(this.assetUrl(`v${bare}`, Browser.file), browser);
  }

  // The release as a user meets it, needing no credentials: the channel's
  // manifest and the download URLs it names, the copy of the manifest the
  // downloads page reads, the Windows channel, and the Browser pointer, each
  // compared with the archives in dist/ (the GitHub bytes once `upload` ran).
  async verify(version) {
    await this.checkoutVersion(version);
    const manifest = await this.publicJson(this.assetUrl(Channel, ManifestFile));
    const policy = await this.releasePolicy();
    const platforms = {};
    for (const artifact of Artifacts) {
      const local = await this.localArtifact(artifact);
      platforms[artifact.platform] = {
        file: artifact.file,
        sha256: local.sha256,
        size: local.size,
        ...(policy[artifact.platform] ?? {}),
      };
    }
    this.verifyManifest(manifest, version, platforms);
    const channel = await this.publicJson(`https://api.github.com/repos/${this.repository()}/releases/tags/${Channel}`);
    if (JSON.stringify(notesManifest(channel.body)) !== JSON.stringify(manifest)) {
      throw new Error(`the ${Channel} notes do not repeat its ${ManifestFile}`);
    }

    await this.verifyDownloads(manifest);
    await this.verifyPublicWindowsUpdate(version, `download/${Channel}`, platforms[Windows.platform]);
    await this.verifyBrowser(version.replace(/^v/, ""), await this.localArtifact(Browser));

    const summary = [
      `## Desktop release ${version}`,
      "",
      `- Update channel: ${this.assetUrl(Channel, ManifestFile)}`,
      ...Artifacts.flatMap(artifact => [
        `- ${artifact.label}: ${manifest.platforms[artifact.platform].url}`,
        `- ${artifact.label} SHA-256: \`${platforms[artifact.platform].sha256}\``,
      ]),
      "",
    ].join("\n");
    console.log(summary);
    if (process.env.GITHUB_STEP_SUMMARY) await appendFile(process.env.GITHUB_STEP_SUMMARY, summary);
  }

  // Follow GitHub's redirect to its asset host and hash the streamed bytes.
  async verifyDownload(url, local) {
    const download = await fetch(url, { headers: { "accept-encoding": "identity" } });
    if (!download.ok) throw new Error(`GET ${url} failed: HTTP ${download.status}`);
    const hash = createHash("sha256");
    let size = 0;
    for await (const chunk of download.body) {
      hash.update(chunk);
      size += chunk.length;
    }
    if (size !== local.size || hash.digest("hex") !== local.sha256) {
      throw new Error(`download digest mismatch: ${url}`);
    }
  }

  async verifyDownloads(manifest) {
    for (const artifact of Artifacts) {
      const { url } = manifest.platforms[artifact.platform];
      await this.verifyDownload(url, await this.localArtifact(artifact));
      console.log(`${artifact.platform} ok: ${url}`);
    }
  }

  // What the channel serves now.
  async status() {
    for (const file of [ManifestFile, CurrentFile]) {
      const url = this.assetUrl(Channel, file);
      const response = await fetch(url);
      console.log(`${url}: ${response.ok ? "" : `HTTP ${response.status}`}`);
      console.log(response.ok ? await response.text() : "");
    }
  }

  async run(command, argument) {
    const version = async () => argument ?? `v${await this.moduleVersion()}`;
    switch (command) {
      case "stamp": return await this.stamp(argument ?? "");
      case "upload": return await this.upload(await version());
      case "publish": return await this.publish(await version());
      case "verify": return await this.verify(await version());
      case "rollback": return await this.rollback(argument ?? "");
      case "status": return await this.status();
      case "browser": return await this.publishBrowser(argument ?? "");
      default: {
        console.error(Usage);
        process.exitCode = 64;
      }
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    await new Release().run(process.argv[2], process.argv[3]);
  } catch (error) {
    console.error(`error: ${error.message}`);
    process.exitCode = 1;
  }
}
