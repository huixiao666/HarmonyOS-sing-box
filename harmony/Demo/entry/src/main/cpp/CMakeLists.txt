cmake_minimum_required(VERSION 3.5.0)
project(entry)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

include_directories(${NATIVERENDER_ROOT_PATH})

# sing-box（Go）以 c-archive 静态链接进 libentry.so
add_library(sbbridge STATIC IMPORTED)
set_target_properties(sbbridge PROPERTIES
    IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/${OHOS_ARCH}/libsbbridge.a)

add_library(entry SHARED napi_init.cpp)

target_link_libraries(entry PUBLIC
    libace_napi.z.so
    libnet_connection.so
    libdl.so
    "-Wl,--whole-archive"
    sbbridge
    "-Wl,--no-whole-archive")

# 打补丁：清掉 Go 运行时产生的 initial-exec TLS 重定位（musl 的 dlopen 不支持）
find_program(NODE_EXE node HINTS "E:/1/tools/node-v24.23.0-win-x64" REQUIRED)
add_custom_command(TARGET entry POST_BUILD
    COMMAND ${NODE_EXE} "E:/1/tools/patch-tls.js" "$<TARGET_FILE:entry>"
    COMMENT "patching TLS relocations for OHOS musl loader")
