#!/bin/sh
# Builds dist/hackerscad-<version>-x86_64.AppImage in the Ubuntu 24.04
# container (packaging/linux/Containerfile, made ready by image.sh), so it
# runs on distributions with glibc 2.39 or newer. Needs podman (or docker: ENGINE=docker).
set -e
root="$(cd "$(dirname "$0")/../.." && pwd)"
engine="${ENGINE:-podman}"
image=hackerscad-appimage
# the image (and OpenCascade's) from GHCR, or built here; the CI makes it
# ready beforehand
[ -n "${SKIP_IMAGE_BUILD:-}" ] || ENGINE="$engine" "$root/packaging/linux/image.sh" > /dev/null
mkdir -p "$root/dist"
# DUB_CACHE: a directory kept between builds for dub's packages and objects
cache=""
[ -z "${DUB_CACHE:-}" ] || { mkdir -p "$DUB_CACHE"; cache="-v $DUB_CACHE:/root/.dub"; }
"$engine" run --rm -e VERSION -e KEEP_NATIVE $cache -v "$root:/src:ro" -v "$root/dist:/dist" "$image" \
    sh /src/packaging/linux/appimage-inside.sh
