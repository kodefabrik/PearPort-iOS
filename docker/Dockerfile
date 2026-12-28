# Everything needed to build the iPhone app on Linux (x86_64). Used by build.sh.
#
# Xcode is not included, because Apple doesn't allow redistributing it.
# "./build.sh sdk" takes the needed parts out of a downloaded copy instead.

FROM rust:1.100.1-slim-bookworm@sha256:47145dcd375f5f2a29b245a79009b5a341c6001cf42e9bff5f5e5ab9f4abf16a AS rust
RUN rustup target add aarch64-apple-ios

# Swift must be the same version as the one inside Xcode: Xcode 27.3 has 6.4.4.
FROM swift:6.4.4-noble@sha256:bebbd782deedca01bba833c13bc9c59fdedfe021d6ef297d257e2ea316998a64

# xtool packs the signed app with zip.
RUN apt-get update \
    && apt-get install -y --no-install-recommends zip \
    && rm -rf /var/lib/apt/lists/*

COPY --from=rust /usr/local/rustup /usr/local/rustup
COPY --from=rust /usr/local/cargo /usr/local/cargo
ENV RUSTUP_HOME=/usr/local/rustup \
    PATH=/usr/local/cargo/bin:$PATH \
    CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=clang \
    CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS=-Clink-arg=-fuse-ld=lld

# An AppImage can't run in a container without FUSE, so it is unpacked.
ADD --checksum=sha256:7cab2f13ae19225909b64b3a82db4018f360ce54dd75f59de6865e64ea025ef3 \
    https://github.com/xtool-org/xtool/releases/download/1.27.0/xtool-x86_64.AppImage /tmp/xtool.AppImage
RUN cd /tmp \
    && chmod +x xtool.AppImage \
    && ./xtool.AppImage --appimage-extract > /dev/null \
    && mv squashfs-root /usr/local/xtool \
    && chmod -R a+rX /usr/local/xtool \
    && ln -s /usr/local/xtool/AppRun /usr/local/bin/xtool \
    && rm xtool.AppImage

WORKDIR /src
