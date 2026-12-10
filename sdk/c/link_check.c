/* A consumer that links the staged archive and nothing else. One call into the
 * engine pulls the library in, so a link that succeeds proves the archive
 * carries what a linker needs rather than leaving a host to discover it. */
#include <stdio.h>
#include "gosslens.h"

int main(void) {
    goss_engine *engine = NULL;
    goss_engine_config config = {0};
    if (goss_engine_create(&config, &engine) != GOSS_OK) return 1;
    if (goss_abi_version() == 0 || goss_safety_category_count() == 0) return 2;
    printf("link-check: abi %u, categories %u\n", goss_abi_version(), goss_safety_category_count());
    goss_engine_destroy(engine);
    return 0;
}
