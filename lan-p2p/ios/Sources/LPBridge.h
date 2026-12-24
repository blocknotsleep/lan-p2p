#ifndef LP_BRIDGE_H
#define LP_BRIDGE_H
#include <stdint.h>

typedef void (*LPProgress)(void *ctx, uint64_t done, uint64_t total);
// The call, including all progress callbacks, completes before the pointer is returned.
char *lp_call(const char *state_dir, const char *request_json, LPProgress progress, void *ctx);
void lp_free(char *result);
#endif
