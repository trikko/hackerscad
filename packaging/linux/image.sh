#!/bin/sh
# The images the Linux AppImage and the CI's tests are built in, made ready
# here and named hackerscad-appimage. Two images: OpenCascade's
# (occt.Containerfile, most of an hour), named after the hash of its file, and
# the one built on it (Containerfile: compiler, GTK, AppImage tools, a few
# minutes), named after the hash of its file and of OpenCascade's name. Each
# is taken if already here, else pulled from GHCR, else built (and with
# --push sent to GHCR, as the CI does on main). Prints the second image's
# name. Needs podman (or docker: ENGINE=docker).
set -e
here="$(cd "$(dirname "$0")" && pwd)"
engine="${ENGINE:-podman}"
registry="${REGISTRY:-ghcr.io/trikko/hackerscad}"
push=""
[ "${1:-}" = --push ] && push=1

hash() { sha256sum | cut -c1-16; }
occt="$registry-occt:$(hash < "$here/occt.Containerfile")"
env="$registry-env:$( (cat "$here/Containerfile"; echo "$occt") | hash)"

# ready NAME FILE [BUILD ARGS…]: the image here, pulled or built
ready() {
    name="$1"; file="$2"; shift 2
    [ -n "$("$engine" images -q "$name" 2>/dev/null)" ] && return 0
    "$engine" pull -q "$name" >&2 2>/dev/null && return 0
    echo "building $name (from $(basename "$file"))" >&2
    "$engine" build -t "$name" -f "$file" "$@" "$here" >&2
    [ -z "$push" ] || "$engine" push -q "$name" >&2
}

ready "$occt" "$here/occt.Containerfile"
ready "$env" "$here/Containerfile" --build-arg "OCCT_IMAGE=$occt"
"$engine" tag "$env" hackerscad-appimage
echo "$env"
