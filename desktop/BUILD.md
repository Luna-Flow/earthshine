# Desktop build

The Desktop build has one sequential implementation:
`package/build.mjs`. It runs on Node 22 and uses only Node's standard library
plus the project tools already required by the build (`moon`, `moonx`, `curl`,
and `tar`).

| Owner | Responsibility |
| --- | --- |
| Moon | Compile the host, engine, and JavaScript frontends. |
| `package/build.mjs` | Download verified browser/native inputs, generate browser assets, and stage Earthshine resources. |
| Proton | Run development CEF, create packages, sign, and notarize. |

The packages at `package/macos`, `package/windows`, `package/linux`,
`package/browser`, and `package/dev` preserve the existing `moon run`
commands. Each contains only a main function that forwards untouched arguments
through `package/internal/cli`; all parsing and build decisions live in
`package/build.mjs`. The entry packages belong to the `desktop` module and
support only the native target. They invoke backend and frontend builds through
the script, so `desktop` does not depend on either module.

## Commands

From the repository root:

```sh
# Current host's debug package
just desktop-package

# Development host
just desktop-dev

# Browser console
moon run ./desktop/package/browser

# Static checks for the build program and Moon entry packages
just desktop-build-scripts-check
```

The platform commands remain compatible:

```sh
# macOS; defaults to a debug app and opens it
moon run ./desktop/package/macos
moon run ./desktop/package/macos -- \
  --release --no-open --target dmg --target zip \
  --sign "Developer ID Application: Name (TEAMID)" \
  --notarize openseek

# Windows; defaults to ZIP and installer
moon run ./desktop/package/windows
moon run ./desktop/package/windows --target native -- --release --target installer

# Linux AppImage
moon run ./desktop/package/linux -- --release

# Browser release and development host
moon run ./desktop/package/browser -- --release
moon run ./desktop/package/dev
```

Windows installer builds require NSIS (`makensis.exe` on `PATH`). Only the
release workflow installs NSIS 3.12.0 through Chocolatey; ordinary Windows CI
builds and uploads the unpacked app. Both jobs set `CL=/bigobj` for MSVC.
The release workflow builds the installer and publishes
`Earthshine-windows-x64-setup.exe`; `--target zip` remains available for local
portable builds.

Browser inputs and the standalone esbuild executable are fixed-version
upstream distributions with checked-in SHA-256 digests. Builds cache only
their downloaded archives; extraction and generated files are recreated on
every run. The same esbuild minifies the MoonBit-built `frontend.js` for a
release console bundle; a debug bundle copies the unminified output, and the
unminified MoonBit output is always in
`_build/js/<profile>/build/openseek_desktop/frontend/frontend.js`.

`--notarize` requires `--sign` and `--target dmg`. `--sign` requires a
distribution target (`dmg` or `zip`). A failed SHA-256 check deletes the
invalid archive and stops immediately.

## Cloud browser releases

Versioned Browser archives include a dedicated `cloud.html` for the hosted
`/cloud` routes. It starts fetching the selected release's frontend from ESA
while the browser parses the head. An error or a four-second delay starts the
same release's module from the application origin. Older archives continue
to use their packaged `index.html`.

## Releases and the update channel

Releases are GitHub Releases of
[Luna-Flow/earthshine](https://github.com/Luna-Flow/earthshine/releases),
written by `scripts/release.mjs` with the workflow's `GITHUB_TOKEN`
(`contents: write`). No workflow publishes on a push or a schedule; each is
dispatched by hand on `main`.

- **Desktop release** (`.github/workflows/desktop-release.yml`, dispatched
  with a version `X.Y.Z`) builds macOS, Windows, Android, and the Browser
  bundle, attaches them to a draft `vX.Y.Z`, makes it public and the
  repository's latest release, and then points the update channel at it.
  The release keeps its own `latest.json` and `current.json`, so
  `node desktop/scripts/release.mjs rollback vX.Y.Z` can point the channel at
  it again.
- **Browser release** (`.github/workflows/browser-release.yml`) publishes a
  console-only bundle as the prerelease `vbrowser-<run>.<attempt>` and points
  the channel's `current.json` at it. Only the Android app follows it.
- **CLI release** (`.github/workflows/cli-release.yml`) publishes the native
  CLI archives as `cli-v<version>`, never marked latest. SSH hosts download
  the version stamped into `backend/ssh/version.mbt` from it.

The `update-channel` release is a fixed prerelease whose assets every
installed app polls: `latest.json` (the Desktop and Android manifest),
`current.json` (the Browser bundle the Android app runs), and Proton's signed
`windows-update.json` with its `.sig`. Each publish replaces them; the
packages they name stay on their versioned releases. Its notes repeat
`latest.json` in a `json` block, because the browser downloads page can read
a release through the GitHub API but not a release asset, whose download
redirect has no CORS header. Clients address the channel by its tag, not
through GitHub's latest release: that moves to whichever non-prerelease is
published last, so a CLI release or one made by hand would otherwise take
over every app's updates. Replacing an asset leaves a moment without it,
which clients read as "no update".

The release jobs need signing material configured on the repository before
the first release: `APPLE_TEAM_ID`, `MACOS_SIGNING_IDENTITY` and
`OPENSEEK_WINDOWS_UPDATE_PUBLIC_KEY` as variables; `MACOS_CERTIFICATE_P12`,
`MACOS_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`,
`OPENSEEK_WINDOWS_UPDATE_PRIVATE_KEY` and the Android keystore secrets listed
in [android/README.md](../android/README.md) as secrets.

## Execution order

Package commands perform these steps:

1. compile the frontend, prepare the browser assets, and compile viz;
2. set up the Proton CEF runtime;
3. compile the engine (on Linux, compile the window host first);
4. MoonBit seed download and `moonc -v` verification;
5. staging of the fixed `earthshine/` tree;
6. one `proton_cli package` invocation for the requested formats.

`package/dev` builds the frontend, viz, and engine, then calls
`proton_cli dev --no-frontend`. Proton supplies the CEF environment and
runs the Desktop package; there is no second development launcher.

## Resource tree

All installed platforms receive the same application-owned tree:

```text
earthshine/
  web/
    index.html
    assets/
      frontend.js
      app.css
      viewer.css
      codicon.ttf
      xterm.js
      xterm.css
      relative-time.js
      fonts/
      vendor/pdfjs/
      pdf-runtime.js
      mermaid/
      manifest.json, icon-*.png, apple-touch-icon.png
    viz/
  bin/
    openseek[.exe]
  toolchains/moonbit/<platform>/
```

`proton.project.json` includes `earthshine/**`. Runtime code starts at
`@proton.resource_dir()` and appends paths below this tree. The platform outer
directories remain Proton details:

- macOS: `Earthshine.app/Contents/Resources/earthshine/`
- Linux: `usr/Resources/earthshine/`
- Windows: `Resources/earthshine/`

On macOS, the engine uses `target/moonbuild/macos-12.0` to isolate its
build cache. Proton builds the window host in `app/moon.work` when it packages
the app. Both builds receive `MACOSX_DEPLOYMENT_TARGET=12.0`.
On Windows, only the staged engine copy has its PE subsystem changed to GUI.

Downloaded archives stay under `desktop/target/`. Generated browser assets are
written below `desktop/target/web/`; source entrypoints live under
`desktop/frontend/build/`.

## Validation limits

The shared JavaScript parses on every host, but final native packages must
still be tested on their target operating systems. In particular, validate
AppImage dependencies on Linux, the portable ZIP and installer on Windows, and
the actual signatures and notarization ticket on macOS.
