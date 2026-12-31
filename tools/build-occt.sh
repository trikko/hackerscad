#!/bin/bash
# Builds OpenCascade into build/occt, for Linux and macOS: the version the
# packages are made with, whatever the system has. hackerscad builds on it
# when it is there (tools/build-native.sh); delete build/occt to go back to
# the system's. Only the modules hackerscad links.
# On macOS it is also without fused multiply-adds: clang fuses a * b + c into
# one instruction on Apple Silicon (-ffp-contract=on), which rounds otherwise
# than x86 does, and OCCT 7.9.3's mesher then looped for ever on some faces
# (BRepMesh_Delaun::frontierAdjust, on a fillet's long cylinder beside a
# B-spline one).
# Usage: tools/build-occt.sh   (needs cmake and freetype; on macOS Homebrew's;
# ten minutes or so on 16 cores). Then build hackerscad with dub's --force, once.
set -e
cd "$(dirname "$0")/.."
version=8.0.2
sha=4b3ecaa559cd4f772a8a763668ca692bf79a36b05c41e8871139eb8d4625de9c
prefix="$PWD/build/occt"
work="$PWD/build/occt-src"
mkdir -p "$work"
if [ "$(uname -s)" = Darwin ]; then
    system=("-D3RDPARTY_FREETYPE_DIR=$(brew --prefix)/opt/freetype")
    sum="shasum -a 256"
    cores="$(sysctl -n hw.ncpu)"
else
    # its libraries find each other, wherever the folder is
    system=('-DCMAKE_INSTALL_RPATH=$ORIGIN' -DUSE_OPENGL=OFF -DUSE_GLES2=OFF)
    sum=sha256sum
    cores="$(nproc)"
fi
if ! [ -f "$work/OCCT-${version//./_}/CMakeLists.txt" ]; then
    curl -fsSL --retry 3 -o "$work/occt.tar.gz" \
        "https://github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/V${version//./_}.tar.gz"
    echo "$sha  $work/occt.tar.gz" | $sum -c -
    tar xzf "$work/occt.tar.gz" -C "$work"
fi
cmake -S "$work/OCCT-${version//./_}" -B "$work/build" -DCMAKE_BUILD_TYPE=Release \
    -DINSTALL_DIR="$prefix" -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_C_FLAGS=-ffp-contract=off -DCMAKE_CXX_FLAGS=-ffp-contract=off \
    -DBUILD_RELEASE_DISABLE_EXCEPTIONS=OFF \
    -DBUILD_MODULE_ApplicationFramework=OFF -DBUILD_MODULE_Draw=OFF -DBUILD_MODULE_DETools=OFF \
    -DBUILD_DOC_Overview=OFF -DUSE_TK=OFF -DUSE_TBB=OFF -DUSE_VTK=OFF -DUSE_FREEIMAGE=OFF \
    -DUSE_RAPIDJSON=OFF -DUSE_DRACO=OFF -DUSE_FREETYPE=ON "${system[@]}"
cmake --build "$work/build" --parallel "$cores" --target install
rm -rf "$work"
