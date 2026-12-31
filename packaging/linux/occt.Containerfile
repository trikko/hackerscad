# OpenCascade for the Linux AppImage, built from source (Ubuntu ships 7.6) in
# /opt/occt. An image of its own, kept on GHCR under the hash of this file:
# it takes most of an hour, and the image the AppImage is built in
# (Containerfile) copies it, so changing the compiler or the AppImage tools
# does not build it again. Built by image.sh.
FROM ubuntu:24.04
# links the image on GHCR to the repository, so the CI can pull it
LABEL org.opencontainers.image.source=https://github.com/trikko/hackerscad

ARG OCCT_VERSION=8_0_2
ARG OCCT_SHA256=4b3ecaa559cd4f772a8a763668ca692bf79a36b05c41e8871139eb8d4625de9c

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential cmake ninja-build curl ca-certificates \
        libfreetype-dev libfontconfig-dev libgl-dev libx11-dev \
    && rm -rf /var/lib/apt/lists/*

# only the modules hackerscad uses (no Draw, no OpenGL driver); its checks
# kept in a release build, as Arch and Homebrew keep them: without them a
# failed construction gives back nothing instead of raising, and code that
# counts on the exception goes on with a null curve
RUN curl -fsSL --retry 3 -o /tmp/occt.tar.gz https://github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/V${OCCT_VERSION}.tar.gz \
    && echo "${OCCT_SHA256}  /tmp/occt.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/occt.tar.gz -C /tmp && mv /tmp/OCCT-${OCCT_VERSION} /tmp/occt \
    && cmake -S /tmp/occt -B /tmp/occt-build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DBUILD_RELEASE_DISABLE_EXCEPTIONS=OFF -DINSTALL_DIR=/opt/occt \
        -DBUILD_LIBRARY_TYPE=Shared -DBUILD_DOC_Overview=OFF \
        -DBUILD_MODULE_ApplicationFramework=OFF -DBUILD_MODULE_Draw=OFF -DBUILD_MODULE_DETools=OFF \
        -DBUILD_MODULE_DataExchange=ON -DBUILD_MODULE_Visualization=ON \
        -DBUILD_MODULE_ModelingAlgorithms=ON -DBUILD_MODULE_ModelingData=ON \
        -DUSE_FREETYPE=ON -DUSE_OPENGL=OFF -DUSE_GLES2=OFF -DUSE_TK=OFF -DUSE_TBB=OFF -DUSE_VTK=OFF \
        -DUSE_DRACO=OFF -DUSE_RAPIDJSON=OFF -DUSE_FREEIMAGE=OFF -DUSE_OPENVR=OFF -DUSE_FFMPEG=OFF \
    && ninja -C /tmp/occt-build install \
    && rm -rf /tmp/occt /tmp/occt.tar.gz /tmp/occt-build
