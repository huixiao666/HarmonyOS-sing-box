// Each native module owns a dynamic TLS slot. Never overwrite musl's DTV.
// A newly attached C thread must observe a null g before Go binds its M.
static __thread void *sb_go_g;

__attribute__((visibility("hidden")))
void *sb_ohos_load_g(void) { return sb_go_g; }

__attribute__((visibility("hidden")))
void sb_ohos_save_g(void *g) { sb_go_g = g; }
