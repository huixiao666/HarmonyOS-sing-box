# AI生成
cmake_minimum_required(VERSION 3.5.0)
project(entry)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

include_directories(${NATIVERENDER_ROOT_PATH})

# sing-box（Go）以 c-archive 静态链接进 libentry.so
add_library(sbbridge STATIC IMPORTED)
set_target_properties(sbbridge PROPERTIES
    IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/${OHOS_ARCH}/libsbbridge.a)

add_library(entry SHARED napi_init.cpp tailscale_ipc.cpp network_info.cpp)

target_link_libraries(entry PUBLIC
    libace_napi.z.so
    libnet_connection.so
    libdl.so
    "-Wl,-Bsymbolic"
    "-Wl,--whole-archive"
    sbbridge
    "-Wl,--no-whole-archive")

# 校验动态 TLS：禁止重新引入 musl dlopen 不支持的 initial-exec 重定位
# 工具路径相对工程根解析（cpp -> main -> src -> entry -> Demo -> harmony -> 工程根），
# 避免工程换目录/换机器后构建直接失败。
set(TOOLS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../tools")
find_program(NODE_EXE node HINTS
    "${TOOLS_DIR}/node-v24.23.0-win-x64"
    "$ENV{DEVECO_HOME}/tools/node"
    "E:/Program Files/Huawei/DevEco Studio/tools/node"
    "C:/Program Files/Huawei/DevEco Studio/tools/node")
if(NOT NODE_EXE)
    message(FATAL_ERROR "node.exe not found; set DEVECO_HOME or install node")
endif()
if(NOT EXISTS "${TOOLS_DIR}/patch-tls.js")
    message(FATAL_ERROR "patch-tls.js not found at ${TOOLS_DIR}")
endif()
add_custom_command(TARGET entry POST_BUILD
    COMMAND ${NODE_EXE} "${TOOLS_DIR}/patch-tls.js" "$<TARGET_FILE:entry>"
    COMMENT "checking TLS relocations for OHOS musl loader")
# ===== 第二个内核：官方版，单独一个 NAPI 模块（用于验证两内核共存）=====
add_library(sbbridge_official STATIC IMPORTED)
set_target_properties(sbbridge_official PROPERTIES
    IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/${OHOS_ARCH}/libsbbridge_official.a)

# Cronet is not folded into the Go c-archive; link it explicitly for the
# official kernel so with_naive_outbound symbols resolve in libkernel_official.so.
# Its archive uses CREL compressed relocations, which the OHOS LLD 15 does not
# understand, so this target is linked with a newer LLD passed via --ld-path.
add_library(cronet STATIC IMPORTED)
set_target_properties(cronet PROPERTIES
    IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/${OHOS_ARCH}/libcronet_arm64_musl.a)

set(SB_CRONET_LLD "E:/1/tools/lld-23/ld.lld.exe" CACHE FILEPATH
    "LLD >= 20 needed to link CREL relocations in libcronet_arm64_musl.a")
if(NOT EXISTS "${SB_CRONET_LLD}")
    message(FATAL_ERROR "Modern LLD not found for Cronet CREL relocations: ${SB_CRONET_LLD}")
endif()

add_library(kernel_official SHARED napi_init.cpp tailscale_ipc.cpp network_info.cpp cronet_compat.cpp)
target_compile_definitions(kernel_official PRIVATE NM_MODNAME="kernel_official")
target_link_libraries(kernel_official PUBLIC
    libace_napi.z.so
    libnet_connection.so
    libdl.so
    # 与 entry 一致优先绑定本库符号：两个内核 .so 导出同名 N-API/Tailscale/bind 符号且各有独立的
    # g_defaultNet，缺少 -Bsymbolic 时官方内核内部调用可能被先加载的 libentry.so 抢占。
    "-Wl,-Bsymbolic"
    "-Wl,--whole-archive"
    sbbridge_official
    "-Wl,--no-whole-archive"
    cronet)
target_link_options(kernel_official PRIVATE "--ld-path=${SB_CRONET_LLD}")

add_custom_command(TARGET kernel_official POST_BUILD
    COMMAND ${NODE_EXE} "${TOOLS_DIR}/patch-tls.js" "$<TARGET_FILE:kernel_official>"
    COMMENT "checking TLS relocations for kernel_official")
