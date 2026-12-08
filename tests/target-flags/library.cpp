#ifndef TARGET_LIBRARY
#error Missing library flags
#endif
static_assert(FLAG_VALUE == 2);
[[deprecated]] int old_value() { return FLAG_VALUE; }
int value() { return old_value(); }
