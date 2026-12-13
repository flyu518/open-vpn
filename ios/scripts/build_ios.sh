#!/usr/bin/env bash
set -euo pipefail

ios_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
configuration="${CONFIGURATION:-Debug}"
build_root="${BUILD_ROOT:-${ios_root}/build}"

if [[ ! -f "${ios_root}/build/openssl/iphoneos/lib/libssl.a" ]]; then
    echo "缺少设备版 OpenSSL 静态库，请先运行 scripts/build_openssl.sh。" >&2
    exit 1
fi
if ! command -v xcodegen >/dev/null 2>&1; then
    echo "缺少 xcodegen，请先执行 brew install xcodegen。" >&2
    exit 1
fi

cd "${ios_root}"
xcodegen generate
xcodebuild \
    -project OpenVPNiOS.xcodeproj \
    -target OpenVPNiOS \
    -configuration "${configuration}" \
    -sdk iphoneos \
    SYMROOT="${build_root}" \
    CODE_SIGNING_ALLOWED=NO \
    build
