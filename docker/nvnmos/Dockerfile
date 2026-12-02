# libnvnmos, NVIDIA's C API over nmos-cpp: the NMOS Node the compositor links.
#
# Built apart from the compositor because its dependencies -- nmos-cpp, Boost,
# cpprestsdk, OpenSSL and the rest -- are compiled from source by Conan, which
# takes the better part of an hour on a CI runner. The result is published as
# its own image, tagged by NVNMOS_REF, and only rebuilt when that changes.
#
# The dependencies are linked statically into libnvnmos.so, which then needs
# nothing beyond libc and libstdc++, so the image carries that one file and,
# under share/sbom/, the CycloneDX record of what went into it: NvNmos with
# its patches and every package of the conan graph. No package manager on a
# consuming image knows them, so an image SBOM lists them only from there.
#
# Debian trixie, the release the go-mxl runtime image is based on, so the
# library resolves against the same libc and libstdc++ it runs with.

ARG NVNMOS_REF

FROM debian:trixie AS build

ARG NVNMOS_REF
ENV DEBIAN_FRONTEND=noninteractive PIP_BREAK_SYSTEM_PACKAGES=1
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        cmake \
        git \
        jq \
        python3-pip \
    && rm -rf /var/lib/apt/lists/* \
    && pip install conan~=2.2 \
    && conan profile detect \
    && printf '%s\n' 'core.download:retry=8' 'core.download:retry_wait=15' \
        >> "$(conan config home)/global.conf"
# Every dependency is compiled from source fetched from its upstream host,
# and conan's default of two retries five seconds apart lost a build to one
# host being unreachable for ten seconds.

# The commit pins libnvnmos, and its conan.lock pins every dependency. The
# dependencies are installed before the patches are applied, so that layer is
# cached across a patch change: the patches change NvNmos, not what it builds
# against.
RUN test -n "${NVNMOS_REF}" \
 && git clone https://github.com/NVIDIA/nvnmos.git /nvnmos \
 && git -C /nvnmos checkout --quiet "${NVNMOS_REF}"
WORKDIR /nvnmos
# The lock pins zlib 1.3.2, which carries CVE-2026-85091, fixed in 1.4. zlib
# comes in only through version ranges of other packages, so a newer entry in
# the lock is the one they resolve to. Drop this once NVNMOS_REF moves to a
# conan.lock that pins zlib 1.4 or later itself.
RUN conan lock add \
        --requires=zlib/1.4 \
        --build-requires=zlib/1.4 \
        --lockfile=src/conan.lock \
        --lockfile-out=src/conan.lock
RUN conan install src \
        --settings:all build_type=Release \
        --build=missing \
        --output-folder=src/conan \
        --lockfile=src/conan.lock \
        -o '*:shared=False' \
        --format=json > /tmp/conan-graph.json
COPY patches /patches
COPY sbom.sh /tmp/sbom.sh
RUN for p in /patches/*.patch; do git apply --verbose "$p"; done \
 && cmake -B build \
        -DCMAKE_TOOLCHAIN_FILE=conan/conan_toolchain.cmake \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=ON \
        -DNVNMOS_BUILD_EXAMPLES=OFF \
        src \
 && cmake --build build --parallel \
 && cmake --install build --prefix /opt/nvnmos \
 && cp LICENSE /opt/nvnmos/LICENSE \
 && sh /tmp/sbom.sh git /opt/nvnmos/share/sbom/nvnmos.cdx.json nvnmos /nvnmos /patches/*.patch \
 && sh /tmp/sbom.sh conan /opt/nvnmos/share/sbom/nvnmos.cdx.json /tmp/conan-graph.json

FROM scratch
COPY --from=build /opt/nvnmos /opt/nvnmos
