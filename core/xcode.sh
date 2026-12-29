#!/bin/sh
# Compiles the Rust library for the iPhone. Xcode runs this before every build of the app.
set -eu
cd "$(dirname "$0")"

# Xcode doesn't know the PATH of the terminal. These are the places rustup installs to.
PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:$PATH"
export PATH

if ! command -v rustup > /dev/null; then
    echo "error: Rust is missing. Install it from https://rustup.rs and build again."
    exit 1
fi
rustup target add aarch64-apple-ios

# Some parts run on the Mac during the build, so they must not get the SDK of the iPhone.
unset SDKROOT
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-27.0}"
cargo build --locked --release --lib --target aarch64-apple-ios
