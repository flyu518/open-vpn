#!/usr/bin/env bash
set -euo pipefail

ios_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source_dir="${OPENSSL_SOURCE_DIR:-/private/tmp/openssl-ios-src}"
jobs="${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
deployment_target="${IOS_DEPLOYMENT_TARGET:-16.0}"

if [[ ! -f "${source_dir}/Configure" ]]; then
    echo "找不到 OpenSSL 源码：${source_dir}" >&2
    echo "先下载并解压 OpenSSL 源码，再设置 OPENSSL_SOURCE_DIR。" >&2
    exit 1
fi

build_openssl() {
    local platform_name="$1"
    local target="$2"
    local build_dir="${ios_root}/build/openssl-${platform_name}"
    local prefix="${ios_root}/build/openssl/${platform_name}"
    local version_flag="-mios-version-min=${deployment_target}"

    if [[ "${platform_name}" == iphonesimulator* ]]; then
        version_flag="-mios-simulator-version-min=${deployment_target}"
    fi

    if [[ -f "${prefix}/lib/libssl.a" && -f "${prefix}/lib/libcrypto.a" ]]; then
        echo "复用已有 OpenSSL：${prefix}"
        return
    fi

    rm -rf "${build_dir}" "${prefix}"
    mkdir -p "${build_dir}"
    (
        cd "${build_dir}"
        "${source_dir}/Configure" "${target}" "${version_flag}" \
            no-shared no-tests no-dso no-async no-engine no-ui-console \
            --prefix="${prefix}" \
            --openssldir="${prefix}/ssl"
        make -j"${jobs}" build_libs
        make install_dev
    )
}

build_openssl iphoneos ios64-xcrun

build_openssl iphonesimulator-x86_64 iossimulator-x86_64-xcrun
build_openssl iphonesimulator-arm64 iossimulator-arm64-xcrun

simulator_output="${ios_root}/build/openssl/iphonesimulator"
simulator_x86_64="${ios_root}/build/openssl/iphonesimulator-x86_64"
simulator_arm64="${ios_root}/build/openssl/iphonesimulator-arm64"
rm -rf "${simulator_output}"
mkdir -p "${simulator_output}/lib" "${simulator_output}/include"
cp -R "${simulator_x86_64}/include/." "${simulator_output}/include/"
lipo -create \
    "${simulator_x86_64}/lib/libssl.a" \
    "${simulator_arm64}/lib/libssl.a" \
    -output "${simulator_output}/lib/libssl.a"
lipo -create \
    "${simulator_x86_64}/lib/libcrypto.a" \
    "${simulator_arm64}/lib/libcrypto.a" \
    -output "${simulator_output}/lib/libcrypto.a"

xxhash_header="${ios_root}/third_party/xxhash/xxhash.h"
if [[ ! -f "${xxhash_header}" ]]; then
    echo "缺少 xxhash 头文件：${xxhash_header}" >&2
    exit 1
fi

echo "OpenSSL iOS 静态库已生成：${ios_root}/build/openssl"
