#!/usr/bin/env bash
# Writes the signed Sparkle appcast (and binary deltas from earlier versions) for the DMGs in a folder.
#
#   scripts/make-appcast.sh <release-dir> <version>
#
# <release-dir> must hold Tether-<version>.dmg. Earlier DMGs and the previous appcast.xml, if present,
# are used to build deltas and keep older entries. Needs `swift build` (or `swift package resolve`)
# to have fetched Sparkle's tools first.
#
# APPCAST_URL_PREFIX overrides where the DMG and deltas are said to live (for testing against a local server).
#
# The signing key comes from SPARKLE_ED_KEY (the private key text, for example a CI secret). It is
# handed to Sparkle on stdin and never written to disk. Without it the login keychain is used.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR="${1:?usage: scripts/make-appcast.sh <release-dir> <version>}"
VERSION="${2:?usage: scripts/make-appcast.sh <release-dir> <version>}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must look like 1.2.3" >&2; exit 64; }

REPO="${GITHUB_REPOSITORY:-Ethan-Hess/Tether}"
TOOL=.build/artifacts/sparkle/Sparkle/bin/generate_appcast
[[ -x "$TOOL" ]] || { echo "Sparkle's tools are missing; run 'swift package resolve' first" >&2; exit 1; }
[[ -f "$DIR/Tether-$VERSION.dmg" ]] || { echo "$DIR/Tether-$VERSION.dmg not found" >&2; exit 1; }

PREV_URLS_FILE="$(mktemp)"
trap 'rm -f "$PREV_URLS_FILE"' EXIT
if [[ -s "$DIR/appcast.xml" ]]; then
  python3 - "$DIR/appcast.xml" "$VERSION" > "$PREV_URLS_FILE" <<'PY'
import json, sys, xml.etree.ElementTree as ET
path, version = sys.argv[1:]
ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
urls = {}
for item in ET.parse(path).getroot().iter("item"):
    sv = item.findtext("sparkle:shortVersionString", namespaces=ns)
    enc = item.find("enclosure")
    if sv and sv != version and enc is not None and enc.get("url"):
        urls[sv] = enc.get("url")
print(json.dumps(urls))
PY
else
  echo '{}' > "$PREV_URLS_FILE"
fi

PREFIX="${APPCAST_URL_PREFIX:-https://github.com/$REPO/releases/download/v$VERSION/}"
ARGS=(--download-url-prefix "$PREFIX")
if [[ -n "${SPARKLE_ED_KEY:-}" ]]; then
  printf '%s' "$SPARKLE_ED_KEY" | "$TOOL" --ed-key-file - "${ARGS[@]}" "$DIR"
else
  "$TOOL" "${ARGS[@]}" "$DIR"
fi

# Preserve previous releases' enclosure URLs (generate_appcast rewrites every DMG in $DIR to
# $PREFIX, even when older DMGs aren't uploaded to the new release) and verify the new release
# is signed and has a strictly higher sparkle:version than every earlier item.
[[ -s "$DIR/appcast.xml" ]] || { echo "no appcast.xml was written" >&2; exit 1; }
python3 - "$DIR/appcast.xml" "$VERSION" "$PREV_URLS_FILE" <<'PY'
import json, re, sys, xml.etree.ElementTree as ET
path, version, prev_urls_path = sys.argv[1:]
ns_uri = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ns = {"sparkle": ns_uri}
for _, (prefix, uri) in ET.iterparse(path, events=("start-ns",)):
    ET.register_namespace(prefix, uri)

with open(prev_urls_path) as f:
    prev_urls = json.load(f)
tree = ET.parse(path)
root = tree.getroot()

restored = 0
new_item = None
others = []
for item in root.iter("item"):
    sv = item.findtext("sparkle:shortVersionString", namespaces=ns)
    bv = item.findtext("sparkle:version", namespaces=ns)
    enc = item.find("enclosure")
    if sv == version:
        new_item = (item, bv)
    else:
        if sv in prev_urls and enc is not None and enc.get("url") != prev_urls[sv]:
            enc.set("url", prev_urls[sv])
            restored += 1
        if bv and re.fullmatch(r"[0-9]+", bv):
            others.append((sv, int(bv)))

if restored:
    tree.write(path, encoding="utf-8", xml_declaration=True)
    print(f"appcast: preserved {restored} previous enclosure URL(s)")

if new_item is None:
    sys.exit(f"appcast has no entry for {version}")
item, new_bv = new_item
enc = item.find("enclosure")
sig = enc.get("{%s}edSignature" % ns_uri) if enc is not None else None
if not sig:
    sys.exit(f"appcast entry for {version} has no edSignature")
if not (new_bv and re.fullmatch(r"[1-9][0-9]*", new_bv)):
    sys.exit(f"appcast entry for {version} has non-numeric sparkle:version '{new_bv}'")
new_build = int(new_bv)
for old_sv, old_build in others:
    if new_build <= old_build:
        sys.exit(f"appcast build {new_build} ({version}) must be > {old_build} ({old_sv})")
print(f"appcast ok: {version} (build {new_build}) is signed and newer than previous releases")
PY
