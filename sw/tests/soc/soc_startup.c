/* C startup must initialise .bss even on dirty RAM and on a warm restart. */
#include "soc_test.h"

static volatile unsigned char bytes[19];
static volatile unsigned int words[64];
static volatile unsigned int initialised = 0x12345678u;

int main(void)
{
    CHECK(initialised == 0x12345678u, 2);
    for (unsigned int i = 0; i < sizeof(bytes); i++) {
        CHECK(bytes[i] == 0u, 3);
        bytes[i] = (unsigned char)(i + 1u);
    }
    for (unsigned int i = 0; i < 64; i++) {
        CHECK(words[i] == 0u, 4);
        words[i] = 0x5a5a0000u + i;
    }
    for (unsigned int i = 0; i < 64; i++) {
        CHECK(words[i] == 0x5a5a0000u + i, 5);
    }
    test_pass();
    return 0;
}
