#!/usr/bin/env bash
# Build PearPort and install it on an iPhone from Linux, using Docker.
# On a Mac, open PearPort.xcodeproj in Xcode instead.
#
#   ./build.sh sdk <Xcode.xip>   once: take the iOS SDK out of Xcode 27.3 (needs 10 GB free, keeps 3.5)
#   ./build.sh login             once: sign in with the Apple account for test builds
#   ./build.sh                   build, sign and install on the connected iPhone
#   ./build.sh image             install Apple's developer image, which contains the location service
#   ./build.sh pair              give the installed app its pairing record
#   ./build.sh compile           only build, needs no iPhone and no login
#   ./build.sh test              run the tests
#   ./build.sh licenses          after changing the Rust libraries: write their licenses
#   ./build.sh shell [command]   open a shell, or run a command, in the build environment
#
# The SDK and the login are kept in ~/.local/share/pearport-ios, outside this repository.
set -euo pipefail

fail() {
    echo "$1" >&2
    exit 1
}

[ "$(uname)" = Linux ] || fail "This script is for Linux. On a Mac, open PearPort.xcodeproj in Xcode."

command=${1:-install}
[ $# -eq 0 ] || shift

case $command in
    sdk)
        [ $# -eq 1 ] || fail "Usage: ./build.sh sdk <Xcode.xip>"
        xcode=$(realpath -e -- "$1") || exit 1
        ;;
    login | compile | install | image | pair | test | licenses | shell) ;;
    *) fail "Unknown command: $command. The top of build.sh lists the commands." ;;
esac
cd "$(dirname "$0")"

docker info > /dev/null 2>&1 || fail "Docker is not installed, not running, or needs sudo."

data=${XDG_DATA_HOME:-$HOME/.local/share}/pearport-ios
sdk=$data/.swiftpm/swift-sdks/darwin.artifactbundle
mkdir -p "$data"
chmod 700 "$data"

# Named after the Dockerfile's content, so it is rebuilt only when that changes.
image=pearport-ios-build:$(sha256sum docker/Dockerfile | cut -c1-12)
docker image inspect "$image" > /dev/null 2>&1 || docker build --tag "$image" docker

# in_docker [docker options] -- command
in_docker() {
    local options=()
    while [ "$1" != -- ]; do
        options+=("$1")
        shift
    done
    shift
    if [ -t 0 ] && [ -t 1 ]; then options+=(--interactive --tty); fi

    # Swift programs, xtool included, ignore HOME and only follow CFFIXED_USER_HOME.
    docker run --rm --init --security-opt label=disable --user "$(id -u):$(id -g)" \
        --env HOME=/home/build --env CFFIXED_USER_HOME=/home/build --env CARGO_HOME=/home/build/.cargo \
        --volume "$data:/home/build" --volume "$PWD:/src" \
        "${options[@]}" "$image" "$@"
}

need_sdk() {
    [ -d "$sdk" ] || fail "The iOS SDK is missing. Run: ./build.sh sdk <Xcode.xip>"
}

# with_iphone command
with_iphone() {
    # usbmuxd only runs while an iPhone is connected, but its socket can stay behind.
    { [ -S /var/run/usbmuxd ] && pgrep -x usbmuxd > /dev/null; } ||
        fail "No iPhone found. Connect it with a cable, unlock it and tap Trust."
    in_docker --mount type=bind,src=/var/run/usbmuxd,dst=/var/run/usbmuxd -- "$@"
}

build_core() {
    in_docker --workdir /src/core --env IPHONEOS_DEPLOYMENT_TARGET=27.0 -- \
        cargo build --locked --release --lib --target aarch64-apple-ios
    # Only copied when it changed, so that the app isn't linked again for nothing.
    cp --update core/target/aarch64-apple-ios/release/libpearport_core.a \
        core/PearPortCore.xcframework/ios-arm64/
}

# Downloads what is missing of the developer image. The iPhone only accepts it with a
# signature from Apple, so a changed file can't be installed.
download_developer_image() {
    local source=https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Cryptex
    local folder=$data/developer-image file
    mkdir -p "$folder"
    for file in BuildManifest.plist Image.dmg Image.dmg.{trustcache,cryptex_info,root_hash}; do
        [ -f "$folder/$file" ] && continue
        curl --fail --location --silent --show-error --output "$folder/$file.part" "$source/$file"
        mv "$folder/$file.part" "$folder/$file"
    done
}

case $command in
    sdk)
        in_docker --mount "type=bind,src=$xcode,dst=/tmp/Xcode.xip,readonly" -- \
            xtool sdk install --slim /tmp/Xcode.xip
        need_sdk
        ;;
    login)
        in_docker -- xtool auth login --mode password
        ;;
    compile)
        need_sdk
        build_core
        in_docker -- xtool dev build
        ;;
    install)
        need_sdk
        build_core
        with_iphone xtool dev run --usb
        ;;
    image)
        download_developer_image
        in_docker --workdir /src/core -- cargo build --locked --release --example image
        with_iphone core/target/release/examples/image /home/build/developer-image
        ;;
    pair)
        in_docker --workdir /src/core -- cargo build --locked --release --example pair
        with_iphone core/target/release/examples/pair
        ;;
    test)
        in_docker --workdir /src/PearPortKit -- swift test
        in_docker --workdir /src/core -- cargo test --locked --lib
        in_docker --workdir /src/helper -- cargo test --locked
        in_docker --workdir /src/core -- cargo run --locked --release --example licenses -- --check
        ;;
    licenses)
        in_docker --workdir /src/core -- cargo run --locked --release --example licenses
        ;;
    shell)
        [ $# -gt 0 ] || set -- bash
        in_docker -- "$@"
        ;;
esac
