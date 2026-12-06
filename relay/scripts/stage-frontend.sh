#!/bin/sh
# Copy the browser frontend bundle into public/, which wrangler deploys as the
# Worker's static assets. The bundle is desktop/dist/browser, built from the
# repository root with:
#
#   moon run ./desktop/package/browser -- --release
#
# Pass another bundle directory as the first argument (for example one
# extracted from a Browser release archive). Without a bundle, a placeholder
# page is staged so the relay still deploys; its API and tunnel work, but
# browsers get no console.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
bundle=${1:-"$here/../desktop/dist/browser"}
public="$here/public"

find "$public" -mindepth 1 ! -name .gitkeep ! -name .assetsignore -exec rm -rf {} +
if [ -f "$bundle/index.html" ] && [ -f "$bundle/assets/frontend.js" ]; then
  cp -R "$bundle"/. "$public"/
  echo "staged $(cd "$bundle" && pwd) into public/"
else
  cat > "$public/index.html" <<'HTML'
<!doctype html>
<meta charset="utf-8">
<title>Earthshine relay</title>
<p>This relay is running, but no browser console was staged. See relay/README.md.</p>
HTML
  echo "no bundle at $bundle; staged a placeholder page" >&2
fi
