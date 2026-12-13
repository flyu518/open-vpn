cmake_minimum_required(VERSION 3.22.1)

project(openvpn_android LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# The Android NDK toolchain restricts package/library discovery to its
# sysroot. vcpkg installs target libraries outside that sysroot.
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)

get_filename_component(REPO_ROOT
    "${CMAKE_CURRENT_LIST_DIR}/../../../../.." ABSOLUTE)
set(OPENVPN3_SOURCE_DIR
    "${REPO_ROOT}/third_party/openvpn3"
    CACHE PATH "Pinned OpenVPN3 source directory")
set(OPENVPN_ANDROID_DEPS_ROOT
    "${REPO_ROOT}/.tools/vcpkg-android"
    CACHE PATH "Android vcpkg install root")

if(ANDROID_ABI STREQUAL "arm64-v8a")
    set(OPENVPN_VCPKG_TRIPLET "arm64-android")
elseif(ANDROID_ABI STREQUAL "x86_64")
    set(OPENVPN_VCPKG_TRIPLET "x64-android")
else()
    message(FATAL_ERROR "Unsupported Android ABI: ${ANDROID_ABI}")
endif()

# vcpkg's --x-install-root points at the installed tree itself, so the
# triplet directory sits directly below the configured root.
set(OPENVPN_DEPS_PREFIX
    "${OPENVPN_ANDROID_DEPS_ROOT}/${OPENVPN_VCPKG_TRIPLET}")
if(EXISTS "${OPENVPN_ANDROID_DEPS_ROOT}/installed/${OPENVPN_VCPKG_TRIPLET}")
    set(OPENVPN_DEPS_PREFIX
        "${OPENVPN_ANDROID_DEPS_ROOT}/installed/${OPENVPN_VCPKG_TRIPLET}")
endif()
list(PREPEND CMAKE_PREFIX_PATH "${OPENVPN_DEPS_PREFIX}")

if(NOT EXISTS "${OPENVPN3_SOURCE_DIR}/client/ovpncli.cpp")
    message(FATAL_ERROR
        "OpenVPN3 source missing at ${OPENVPN3_SOURCE_DIR}. "
        "Run platform/android/prepare.ps1 first.")
endif()

include("${REPO_ROOT}/cmake/ProjectConfig.cmake")
set(OPENVPN_GENERATED_CONFIG_DIR "${CMAKE_CURRENT_BINARY_DIR}/generated")
openvpn_generate_config_header("${OPENVPN_GENERATED_CONFIG_DIR}")

find_package(OpenSSL REQUIRED)
find_package(Threads REQUIRED)
find_package(fmt CONFIG REQUIRED)
find_package(jsoncpp CONFIG REQUIRED)
find_package(lz4 CONFIG REQUIRED)

find_path(ASIO_INCLUDE_DIR NAMES asio.hpp
    HINTS "${OPENVPN_DEPS_PREFIX}/include" NO_DEFAULT_PATH)
find_path(XXHASH_INCLUDE_DIR NAMES xxhash.h
    HINTS "${OPENVPN_DEPS_PREFIX}/include" NO_DEFAULT_PATH)
if(NOT ASIO_INCLUDE_DIR)
    message(FATAL_ERROR "asio.hpp not found in ${OPENVPN_DEPS_PREFIX}")
endif()
if(NOT XXHASH_INCLUDE_DIR)
    message(FATAL_ERROR "xxhash.h not found in ${OPENVPN_DEPS_PREFIX}")
endif()

add_library(openvpn_android SHARED
    "${REPO_ROOT}/core/src/openvpn3_engine.cpp"
    "${REPO_ROOT}/core/src/engine_worker.cpp"
    "${REPO_ROOT}/core/src/vpn_security.cpp"
    "${REPO_ROOT}/platform/android/native/android_tun_bridge.cpp"
    "${REPO_ROOT}/platform/android/native/jni_bridge.cpp"
    "${OPENVPN3_SOURCE_DIR}/openvpn/crypto/data_epoch.cpp"
    "${OPENVPN3_SOURCE_DIR}/openvpn/openssl/xkey/xkey_helper.c"
    "${OPENVPN3_SOURCE_DIR}/openvpn/openssl/xkey/xkey_provider.c"
)

target_include_directories(openvpn_android PRIVATE
    "${OPENVPN_GENERATED_CONFIG_DIR}"
    "${REPO_ROOT}/core/include"
    "${REPO_ROOT}/platform/android/native"
    "${OPENVPN3_SOURCE_DIR}"
    "${OPENVPN3_SOURCE_DIR}/client"
    "${ASIO_INCLUDE_DIR}"
    "${XXHASH_INCLUDE_DIR}"
)

target_compile_definitions(openvpn_android PRIVATE
    ASIO_STANDALONE
    USE_ASIO
    HAVE_LZ4
    USE_OPENSSL
    ENABLE_EXTERNAL_PKI
    HAVE_JSONCPP
    OPENVPN_CORE_API_VISIBILITY_HIDDEN
)

target_compile_options(openvpn_android PRIVATE
    -fexceptions
    -frtti
    -Wall
    -Wextra
    -Wno-unused-parameter
    -Wno-deprecated-declarations
)

target_link_options(openvpn_android PRIVATE
    -Wl,-z,max-page-size=16384
)

target_link_libraries(openvpn_android PRIVATE
    OpenSSL::SSL
    OpenSSL::Crypto
    fmt::fmt
    JsonCpp::JsonCpp
    lz4::lz4
    Threads::Threads
    android
    log
)
