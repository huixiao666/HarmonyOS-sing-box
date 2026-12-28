// Minimal libc compatibility shims for the prebuilt musl Cronet archive.
//
// The libcronet.a shipped by cronet-go is built against a newer musl than the
// HarmonyOS NDK sysroot. Two libc symbols it references are absent there:
//
//   * posix_close(fd, flags) -- used by protobuf's ZeroCopyStream. With flags
//     == 0 this is exactly close(fd), which is what the POSIX interface means.
//   * __res_state() -- used by Chromium's net::ScopedResState. The caller
//     zeroes the returned 568-byte struct and then calls res_init(). Return a
//     TLS buffer of at least that size so those operations stay in bounds.

#include <errno.h>
#include <stddef.h>
#include <unistd.h>

extern "C" __attribute__((visibility("default"))) int posix_close(int fd, int flags) {
    if (flags != 0) {
        errno = EINVAL;
        return -1;
    }
    return close(fd);
}

namespace {
// musl's struct __res_state is 568 bytes on arm64 in the Cronet build.
alignas(16) thread_local unsigned char g_ohos_res_state[1024];
}  // namespace

extern "C" __attribute__((visibility("default"))) void* __res_state(void) {
    return g_ohos_res_state;
}
